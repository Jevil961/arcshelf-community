import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:json_path/json_path.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import 'rule_script.dart';

/// CSS, XPath and JSONPath plus bounded, isolated pure JS transformations.
class RuleEvaluator {
  const RuleEvaluator({this.baseUrl = '', this.key = '', this.page = 1});
  final String baseUrl, key;
  final int page;
  String asText(dynamic value) => value is Element
      ? value.text
      : value is Map || value is List
      ? jsonEncode(value)
      : value?.toString() ?? '';
  String asHtml(dynamic value) =>
      value is Element ? value.outerHtml : asText(value);
  Future<dynamic> script(String code, dynamic value) => RuleScript.evaluate(
    code,
    asHtml(value),
    baseUrl: baseUrl,
    key: key,
    page: page,
  );

  Future<String> template(String value, {bool encodeKey = false}) async {
    value = value
        .replaceAll('searchKey', Uri.encodeQueryComponent(key))
        .replaceAll('searchPage', '$page');
    final matches = RegExp(
      r'\{\{(.*?)\}\}',
      dotAll: true,
    ).allMatches(value).toList();
    for (final match in matches.reversed) {
      final expression = match[1]!.trim();
      final dynamic result;
      if (expression == 'key') {
        result = encodeKey ? Uri.encodeQueryComponent(key) : key;
      } else if (expression == 'page') {
        result = page;
      } else {
        result = await script(expression, '');
      }
      value = value.replaceRange(match.start, match.end, asText(result));
    }
    return value;
  }

  Future<List<dynamic>> list(dynamic input, String rule) async {
    if (rule.trim().isEmpty) return [];
    final result = await _evaluate(input, rule.trim());
    if (result is! List) return result == null ? [] : [result];
    return [
      for (final value in result)
        if (value is List) ...value else if (value != null) value,
    ];
  }

  Future<String> text(dynamic input, String rule) async {
    if (rule.trim().isEmpty) return '';
    final results = await list(input, rule);
    return results
        .map(asText)
        .where((s) => s.trim().isNotEmpty)
        .join('\n')
        .trim();
  }

  Future<dynamic> _evaluate(dynamic input, String rule) async {
    final scriptAt = rule.indexOf('@js:');
    if (scriptAt > 0) {
      final selected = await list(input, rule.substring(0, scriptAt));
      final value = selected.length == 1
          ? selected.single
          : selected.map(asHtml).toList();
      return script(rule.substring(scriptAt + 4), value);
    }
    if (rule.startsWith('@js:') || rule.startsWith('<js>')) {
      final code = rule.startsWith('@js:')
          ? rule.substring(4)
          : rule.substring(4).replaceFirst(RegExp(r'</js>\s*$'), '');
      return script(code, input);
    }
    // Split only outside CSS brackets, quoted values and selector functions.
    final alternatives = splitRule(rule, '||');
    if (alternatives.length > 1) {
      for (final alternative in alternatives) {
        final values = await list(input, alternative);
        if (values.isNotEmpty &&
            values.any((v) => asText(v).trim().isNotEmpty)) {
          return values;
        }
      }
      return <dynamic>[];
    }
    final additions = splitRule(rule, '&&');
    if (additions.length > 1) {
      final values = <dynamic>[];
      for (final addition in additions) {
        values.addAll(await list(input, addition));
      }
      return values;
    }
    final replace = rule.split('##');
    if (replace.length > 1) {
      if (replace.length > 3) throw const FormatException('替换规则格式不受支持');
      final original = await text(input, replace.first);
      final pattern = jsonEncode(replace[1]),
          replacement = jsonEncode(replace.length > 2 ? replace[2] : '');
      return script(
        'String(result).replace(new RegExp($pattern,"g"),$replacement)',
        original,
      );
    }
    if (rule.startsWith('@Json:') || rule.startsWith('@json:')) {
      rule = rule.substring(6);
    }
    if (rule.startsWith(r'$.') || rule.startsWith(r'$[') || rule == r'$') {
      final decoded = input is String ? jsonDecode(input) : input;
      return JsonPath(rule).read(decoded).map((m) => m.value).toList();
    }
    if (input is Map &&
        !rule.startsWith('@') &&
        !rule.startsWith('/') &&
        !rule.startsWith('.')) {
      return JsonPath(r'$.' + rule).read(input).map((m) => m.value).toList();
    }
    final scope = input is Node
        ? input
        : html.parse(asText(input)).documentElement!;
    if (rule.startsWith('@XPath:') ||
        rule.startsWith('//') ||
        rule.startsWith('./')) {
      if (rule.startsWith('@XPath:')) rule = rule.substring(7);
      final result = HtmlXPath.node(scope).query(rule);
      if (rule.contains('/@')) return result.attrs;
      if (rule.endsWith('text()')) {
        return result.nodes.map((n) => n.text).toList();
      }
      return result.nodes.map((n) => n.node).toList();
    }
    rule = rule.replaceFirst(RegExp(r'^@(?:css:|CSS:|@)'), '');
    if (rule.startsWith('@@')) rule = rule.substring(2);
    final chain = splitRule(rule, '@');
    List<dynamic> current = [scope];
    for (var index = 0; index < chain.length; index++) {
      var selector = chain[index].trim();
      if (selector.isEmpty) continue;
      final last = index == chain.length - 1;
      if (last &&
          const {
            'text',
            'textNodes',
            'html',
            'ownText',
            'all',
          }.contains(selector)) {
        return current.map((node) {
          if (node is! Element) return asText(node);
          if (selector == 'html') return node.innerHtml;
          if (selector == 'all') return node.outerHtml;
          if (selector == 'textNodes' || selector == 'ownText') {
            return node.nodes.whereType<Text>().map((n) => n.data).join('\n');
          }
          return node.text;
        }).toList();
      }
      if (last &&
          (index > 0 ||
              const {
                'href',
                'src',
                'data-src',
                'content',
                'title',
                'value',
                'data-original',
              }.contains(selector))) {
        if (RegExp(r'^[\w-]+$').hasMatch(selector)) {
          return current
              .whereType<Element>()
              .map((n) => n.attributes[selector] ?? '')
              .toList();
        }
      }
      selector = selector
          .replaceAllMapped(RegExp(r'\bclass\.([\w-]+)'), (m) => '.${m[1]}')
          .replaceAllMapped(RegExp(r'\bid\.([\w-]+)'), (m) => '#${m[1]}')
          .replaceAllMapped(RegExp(r'\btag\.([\w-]+)'), (m) => m[1]!);
      int? pick;
      final numbered = RegExp(r'^(.*)\.(-?\d+)$').firstMatch(selector);
      if (numbered != null) {
        selector = numbered[1]!;
        pick = int.parse(numbered[2]!);
      }
      final next = <Element>[];
      for (final node in current) {
        if (node is Element) {
          if (selector == 'this') {
            next.add(node);
          } else if (RegExp(r':(?:has|contains|matches)\(')
              .hasMatch(selector)) {
            final selected = await RuleScript.evaluate(
              'java.getStringList(${jsonEncode('$selector@outerHtml')})',
              node.outerHtml,
              baseUrl: baseUrl,
              key: key,
              page: page,
            );
            for (final value in selected as List) {
              final fragment = html.parseFragment(value.toString());
              next.addAll(fragment.children);
            }
          } else {
            next.addAll(node.querySelectorAll(selector));
          }
        } else if (node is Document) {
          next.addAll(node.querySelectorAll(selector));
        }
      }
      if (pick != null) {
        final chosen = pick < 0 ? next.length + pick : pick;
        current = chosen >= 0 && chosen < next.length ? [next[chosen]] : [];
      } else {
        current = next;
      }
    }
    return current;
  }
}

List<String> splitRule(String value, String delimiter) {
  final parts = <String>[];
  var start = 0, depth = 0;
  String? quote;
  for (var i = 0; i < value.length; i++) {
    final c = value[i];
    if (c == '\\') {
      i++;
      continue;
    }
    if (quote != null) {
      if (c == quote) quote = null;
      continue;
    }
    if (c == '"' || c == "'") {
      quote = c;
      continue;
    }
    if (c == '[' || c == '(' || c == '{') {
      depth++;
      continue;
    }
    if (c == ']' || c == ')' || c == '}') {
      depth--;
      continue;
    }
    if (depth == 0 && value.startsWith(delimiter, i)) {
      parts.add(value.substring(start, i));
      i += delimiter.length - 1;
      start = i + 1;
    }
  }
  parts.add(value.substring(start));
  return parts;
}
