import 'package:arcshelf/core/storage/offline_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('OfflineStore path policy', () {
    test('accepts root and descendants only', () {
      final root = p.absolute('sandbox', 'arcshelf_offline');
      expect(OfflineStore.isPathInsideRoot(root, root), isTrue);
      expect(
        OfflineStore.isPathInsideRoot(root, p.join(root, 'v2', 'chapter')),
        isTrue,
      );
      expect(
        OfflineStore.isPathInsideRoot(root, p.join(root, '..', 'outside')),
        isFalse,
      );
      expect(OfflineStore.isPathInsideRoot('${root}_evil', root), isFalse);
      expect(OfflineStore.isPathInsideRoot(root, '${root}_evil'), isFalse);
    });

    test('remote IDs become opaque fixed-length segments', () {
      final segment = OfflineStore.storageSegmentForId('../../etc/passwd');
      expect(segment, hasLength(64));
      expect(segment, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(segment, isNot(contains('..')));
      expect(segment, isNot(contains('/')));
    });
  });
}
