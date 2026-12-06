import 'dart:convert';

final RegExp _keyIdPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

/// Parses compile-time Ed25519 public key sets without depending on shell-safe
/// JSON quoting.
///
/// Preferred format: `key-id:base64-public-key;next-id:base64-public-key`.
/// JSON remains accepted for development, and the unquoted `{key:value}` form
/// emitted by the affected 2.1.7-2.1.9 PowerShell builds is accepted so a
/// repaired client cannot regress if an old build command is reused.
Map<String, String> parseTrustedEd25519Keys(String rawValue) {
  final raw = rawValue.trim();
  if (raw.isEmpty || raw == '{}') return const {};

  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return _validatedEntries(
        decoded.entries.map(
          (entry) => MapEntry(entry.key.toString(), entry.value.toString()),
        ),
      );
    }
  } catch (_) {
    // Fall through to the shell-safe representation.
  }

  final body = raw.startsWith('{') && raw.endsWith('}')
      ? raw.substring(1, raw.length - 1)
      : raw;
  final entries = <MapEntry<String, String>>[];
  for (final part in body.split(RegExp(r'[;,]'))) {
    final item = part.trim();
    if (item.isEmpty) continue;
    final separator = item.indexOf(':');
    if (separator <= 0 || separator == item.length - 1) return const {};
    entries.add(
      MapEntry(
        item.substring(0, separator).trim(),
        item.substring(separator + 1).trim(),
      ),
    );
  }
  return _validatedEntries(entries);
}

Map<String, String> _validatedEntries(
  Iterable<MapEntry<String, String>> entries,
) {
  final result = <String, String>{};
  try {
    for (final entry in entries) {
      if (!_keyIdPattern.hasMatch(entry.key) || result.containsKey(entry.key)) {
        return const {};
      }
      final bytes = base64Decode(entry.value);
      if (bytes.length != 32) return const {};
      result[entry.key] = entry.value;
    }
  } catch (_) {
    return const {};
  }
  return result.isEmpty ? const {} : Map.unmodifiable(result);
}
