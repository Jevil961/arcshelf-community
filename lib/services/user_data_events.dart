import 'package:flutter/foundation.dart';

/// Fires only after local persistence. Sync must never sit on the reader's
/// critical path or turn a failed cloud request into a failed local save.
class UserDataEvents {
  static final changes = ValueNotifier<int>(0);
  static void changed() => changes.value++;
}
