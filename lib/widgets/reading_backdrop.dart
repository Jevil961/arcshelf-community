import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../stores/content_store.dart';
import 'cover_atmosphere.dart';

/// Carry the current book's paper tint through browsing and utility screens.
/// Reader colors remain controlled by the reader's own saved preferences.
class ReadingBackdrop extends StatelessWidget {
  const ReadingBackdrop({super.key, required this.child, this.search = false});
  final Widget child;
  final bool search;
  @override
  Widget build(BuildContext context) {
    final store = context.watch<ContentStore>();
    final item = search && store.searchResults.isNotEmpty
        ? store.searchResults.first
        : store.featuredItem;
    final source = store.sourceForItem(item);
    return CoverAtmosphere(
      cover: item['cover']?.toString() ?? '',
      referer: source?.adapterConfig['cdn_referer']?.toString() ?? '',
      child: child,
    );
  }
}
