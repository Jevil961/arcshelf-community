import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as ed;

import 'apk_plugin_manifest.dart';

/// Metadata only. A repository can describe signed APKs, never executable rules.
class PluginRepositoryDescriptor {
  PluginRepositoryDescriptor(this.url, this.json) {
    if (!pluginHttpsUrl(url) ||
        json['repository_version'] != 1 ||
        name.isEmpty ||
        name.length > 80 ||
        !RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(keyId) ||
        base64Decode(publicKey).length != 32 ||
        !pluginHttpsUrl(homepage) ||
        indexes.isEmpty ||
        indexes.length > 4 ||
        indexes.entries.any(
          (e) =>
              !const {
                'com.arcshelf.preview',
                'com.arcshelf.arcshelfapp',
                'com.arcshelf.community',
                'com.arcshelf.community.debug',
              }.contains(e.key) ||
              !pluginHttpsUrl(e.value),
        )) {
      throw const FormatException('仓库描述无效');
    }
  }
  final String url;
  final Map<String, dynamic> json;
  String get name => json['name'] as String;
  String get homepage => json['homepage'] as String;
  String get keyId => json['key_id'] as String;
  String get publicKey => json['public_key'] as String;
  Map<String, String> get indexes =>
      Map<String, String>.from(json['indexes'] as Map);
  String get fingerprint => sha256.convert(base64Decode(publicKey)).toString();
  String get id => sha256.convert(utf8.encode(url)).toString();

  static String resolveInput(String value) {
    final text = value.trim();
    final shorthand = RegExp(
      r'^([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9._-]{1,100})$',
    ).firstMatch(text);
    if (shorthand != null) {
      return 'https://raw.githubusercontent.com/${shorthand[1]}/${shorthand[2]}/main/repository.json';
    }
    final uri = Uri.tryParse(text);
    if (uri?.host == 'github.com' &&
        uri?.scheme == 'https' &&
        uri?.userInfo.isEmpty == true) {
      final parts = uri!.pathSegments.where((s) => s.isNotEmpty).toList();
      if (parts.length == 2 && shorthand == null) {
        return resolveInput('${parts[0]}/${parts[1]}');
      }
      if (parts.length >= 5 && (parts[2] == 'blob' || parts[2] == 'raw')) {
        final raw =
            'https://raw.githubusercontent.com/${parts[0]}/${parts[1]}/${parts.skip(3).join('/')}';
        if (pluginHttpsUrl(raw)) return raw;
      }
    }
    if (!pluginHttpsUrl(text) || uri?.fragment.isNotEmpty == true) {
      throw const FormatException('请输入 GitHub 用户名/仓库名，或 HTTPS 仓库描述地址');
    }
    return uri!.toString();
  }
}

class PluginRepositoryIndex {
  PluginRepositoryIndex(this.json)
    : plugins = (json['plugins'] as List)
          .map((v) => MarketApkPlugin(pluginMap(v)))
          .toList();
  final Map<String, dynamic> json;
  final List<MarketApkPlugin> plugins;
  int get sequence => json['sequence'] as int;
  bool get fresh =>
      (json['expires_at'] as int) >
      DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String get digest =>
      sha256.convert(utf8.encode(canonicalPluginJson(json))).toString();
  List<int> signingBytes() => [
    ...utf8.encode('ARCSHELF-APK-REPOSITORY-V1\x00'),
    ...utf8.encode(
      canonicalPluginJson({
        for (final key in [
          'repository_version',
          'sequence',
          'host_package',
          'issued_at',
          'expires_at',
          'plugins',
        ])
          key: json[key],
      }),
    ),
  ];

  Future<bool> verify(
    PluginRepositoryDescriptor descriptor,
    String package, {
    int floor = 0,
    String? floorDigest,
    bool requireFresh = true,
  }) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final issued = json['issued_at'] as int;
      final expires = json['expires_at'] as int;
      if (json['repository_version'] != 1 ||
          sequence < 1 ||
          sequence < floor ||
          (sequence == floor && floorDigest != null && digest != floorDigest) ||
          json['host_package'] != package ||
          !descriptor.indexes.containsKey(package) ||
          issued > now + 300 ||
          expires <= issued ||
          expires - issued > 90 * 86400 ||
          (requireFresh && !fresh) ||
          plugins.length > 128 ||
          plugins.map((p) => p.package).toSet().length != plugins.length ||
          json['signature_alg'] != 'ed25519' ||
          json['key_id'] != descriptor.keyId) {
        return false;
      }
      final signature = base64Decode(json['signature'] as String);
      if (signature.length != 64) return false;
      return await ed.Ed25519().verify(
        signingBytes(),
        signature: ed.Signature(
          signature,
          publicKey: ed.SimplePublicKey(
            base64Decode(descriptor.publicKey),
            type: ed.KeyPairType.ed25519,
          ),
        ),
      );
    } catch (_) {
      return false;
    }
  }
}

class UserPluginRepository {
  UserPluginRepository({
    required this.descriptor,
    this.enabled = true,
    this.sequence = 0,
    this.digest,
    this.etag,
    this.index,
  });
  final PluginRepositoryDescriptor descriptor;
  bool enabled;
  int sequence;
  String? digest, etag, error;
  PluginRepositoryIndex? index;
  String get id => descriptor.id;
  bool get ready => enabled && index?.fresh == true;
  Map<String, dynamic> state() => {
    'url': descriptor.url,
    'descriptor': descriptor.json,
    'enabled': enabled,
    'sequence': sequence,
    'digest': digest,
  };
}
