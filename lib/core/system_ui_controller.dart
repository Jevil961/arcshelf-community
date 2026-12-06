import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Serializes global Android/iOS window state changes.
///
/// SystemChrome is process-global, while the reader is only one route. A late
/// immersive request must never overtake the main-shell restore request after
/// the reader is popped. Revisions discard queued stale requests and the
/// Future chains preserve platform-channel ordering for requests already sent.
class AppSystemUiController {
  AppSystemUiController._();

  static const mainOrientations = <DeviceOrientation>[
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ];

  static int _uiRevision = 0;
  static int _orientationRevision = 0;
  static Future<void> _uiQueue = Future<void>.value();
  static Future<void> _orientationQueue = Future<void>.value();
  static Timer? _mainUiRetry;
  static bool _readerActive = false;

  static SystemUiOverlayStyle overlayStyleFor(Brightness brightness) {
    final icons = brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: brightness,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: icons,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
    );
  }

  static void showReaderUi({required bool toolbarVisible}) {
    _readerActive = true;
    _mainUiRetry?.cancel();
    final revision = ++_uiRevision;
    final mode = toolbarVisible
        ? SystemUiMode.edgeToEdge
        : SystemUiMode.immersiveSticky;
    _enqueueUi(revision, mode);
  }

  /// Restores the non-reader window state. Android temporarily rejects system
  /// UI changes immediately after its keyboard closes, so retry once after the
  /// documented one-second cooldown. A newly opened reader increments the
  /// revision and cancels/invalidates this retry.
  static void restoreMainUi({bool retryAfterKeyboardCooldown = true}) {
    _readerActive = false;
    _mainUiRetry?.cancel();
    final revision = ++_uiRevision;
    _enqueueUi(revision, SystemUiMode.edgeToEdge);
    if (retryAfterKeyboardCooldown && Platform.isAndroid) {
      _mainUiRetry = Timer(const Duration(milliseconds: 1100), () {
        if (revision == _uiRevision) {
          _enqueueUi(revision, SystemUiMode.edgeToEdge);
        }
      });
    }
  }

  static void setReaderOrientations(List<DeviceOrientation> orientations) {
    final revision = ++_orientationRevision;
    _enqueueOrientation(revision, List.unmodifiable(orientations));
  }

  static void restoreMainOrientations() {
    final revision = ++_orientationRevision;
    _enqueueOrientation(revision, mainOrientations);
  }

  static void restoreMain({bool retryAfterKeyboardCooldown = true}) {
    restoreMainUi(retryAfterKeyboardCooldown: retryAfterKeyboardCooldown);
    restoreMainOrientations();
  }

  /// MainShell remains mounted below reader routes. It may reassert global
  /// state on resume only when no reader currently owns immersive/orientation
  /// state, otherwise it would break reading mode while returning from the OS.
  static void reassertMainIfNoReader({bool retryAfterKeyboardCooldown = true}) {
    if (_readerActive) return;
    restoreMain(retryAfterKeyboardCooldown: retryAfterKeyboardCooldown);
  }

  static void _enqueueUi(int revision, SystemUiMode mode) {
    _uiQueue = _uiQueue.then((_) async {
      if (revision != _uiRevision) return;
      try {
        await SystemChrome.setEnabledSystemUIMode(mode);
      } on PlatformException {
        // A lifecycle retry or the next route transition will reassert state.
      }
    });
  }

  static void _enqueueOrientation(
    int revision,
    List<DeviceOrientation> orientations,
  ) {
    _orientationQueue = _orientationQueue.then((_) async {
      if (revision != _orientationRevision) return;
      try {
        await SystemChrome.setPreferredOrientations(orientations);
      } on PlatformException {
        // Keep navigation usable even if an OEM rejects rotation changes.
      }
    });
  }

  @visibleForTesting
  static Future<void> debugDrain() async {
    await Future.wait([_uiQueue, _orientationQueue]);
  }

  @visibleForTesting
  static void debugReset() {
    _mainUiRetry?.cancel();
    _mainUiRetry = null;
    _uiRevision++;
    _orientationRevision++;
    _readerActive = false;
  }
}
