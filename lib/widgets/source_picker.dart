import 'package:flutter/material.dart';

import '../models/models.dart';

/// Search a large registry without constructing every source tile up front.
Future<String?> showSourcePicker({
  required BuildContext context,
  required List<SourceInfo> sources,
  required String title,
  String? selectedId,
  String? automaticLabel,
  String? automaticDescription,
  String Function(SourceInfo)? description,
  bool Function(SourceInfo)? enabled,
}) => showModalBottomSheet<String>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _SourcePicker(
    sources: sources,
    title: title,
    selectedId: selectedId,
    automaticLabel: automaticLabel,
    automaticDescription: automaticDescription,
    description: description,
    enabled: enabled,
  ),
);

class _SourcePicker extends StatefulWidget {
  const _SourcePicker({
    required this.sources,
    required this.title,
    this.selectedId,
    this.automaticLabel,
    this.automaticDescription,
    this.description,
    this.enabled,
  });
  final List<SourceInfo> sources;
  final String title;
  final String? selectedId, automaticLabel, automaticDescription;
  final String Function(SourceInfo)? description;
  final bool Function(SourceInfo)? enabled;
  @override
  State<_SourcePicker> createState() => _SourcePickerState();
}

class _SourcePickerState extends State<_SourcePicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final rows = _query.isEmpty
        ? widget.sources
        : widget.sources
              .where(
                (s) => '${s.name} ${s.id} ${s.adapterConfig['base_url'] ?? ''}'
                    .toLowerCase()
                    .contains(_query),
              )
              .toList();
    final hasAutomatic = widget.automaticLabel != null;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SizedBox(
        height: (MediaQuery.sizeOf(context).height - keyboard) * .8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Text(
                widget.title,
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: '搜索来源名称或域名',
                ),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => FocusScope.of(context).unfocus(),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
              child: Text('${rows.length} / ${widget.sources.length} 个来源'),
            ),
            Expanded(
              child: ListView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: rows.length + (hasAutomatic ? 1 : 0),
                itemBuilder: (context, index) {
                  if (hasAutomatic && index == 0) {
                    return ListTile(
                      leading: const Icon(Icons.bolt_rounded),
                      title: Text(widget.automaticLabel!),
                      subtitle: widget.automaticDescription == null
                          ? null
                          : Text(widget.automaticDescription!),
                      trailing: widget.selectedId == 'auto'
                          ? const Icon(Icons.check_circle_rounded)
                          : null,
                      onTap: () => Navigator.of(context).pop('auto'),
                    );
                  }
                  final source = rows[index - (hasAutomatic ? 1 : 0)];
                  return ListTile(
                    key: ValueKey(source.id),
                    enabled: widget.enabled?.call(source) ?? source.ready,
                    leading: Icon(
                      source.contentType == ContentType.comic
                          ? Icons.auto_stories_rounded
                          : Icons.menu_book_rounded,
                    ),
                    title: Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      widget.description?.call(source) ??
                          (source.ready ? '点击切换来源' : '当前不可用'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: source.id == widget.selectedId
                        ? const Icon(Icons.check_circle_rounded)
                        : null,
                    onTap: () => Navigator.of(context).pop(source.id),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
