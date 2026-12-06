import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as cryptography;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/session.dart';
import 'trusted_key_parser.dart';
import 'github_public_file.dart';

const _communityUpdateUrl = String.fromEnvironment(
  'COMMUNITY_UPDATE_URL',
  defaultValue: 'https://raw.githubusercontent.com/Jevil961/arcshelf-community/main/app-update.json',
);

/// 编译期可信 Ed25519 公钥表；首选 shell-safe `key-id:base64;...` 格式。
const String _trustedUpdateKeysValue = String.fromEnvironment(
  'UPDATE_ED25519_PUBLIC_KEYS',
  defaultValue: '{}',
);

/// release 必须显式注入正式签名证书 SHA-256（逗号分隔）；debug 仅信任调试证书。
const String _trustedCertSha256Csv = String.fromEnvironment(
  'UPDATE_TRUSTED_CERT_SHA256',
);
const String _debugCertSha256 =
    'e6f68f5293d708877b7967fd1a3df92a252470adbb5bb696063444e5fb941b4e';

/// 独立签名的应用更新描述（含完整性字段）
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.enabled,
    required this.versionName,
    required this.versionCode,
    required this.forceUpdate,
    required this.downloadUrl,
    this.changelog = '',
    this.apkSha256 = '',
    this.sig = '',
    this.apkSize = 0,
    this.payloadVersion = 0,
    this.signatureAlg = '',
    this.keyId = '',
    this.signature = '',
  });

  final bool enabled;
  final String versionName;
  final int versionCode;
  final bool forceUpdate;
  final String downloadUrl;
  final String changelog;
  final String apkSha256;
  final String sig;
  final int apkSize;
  final int payloadVersion;
  final String signatureAlg;
  final String keyId;
  final String signature;

  AppUpdateInfo copyWith({bool? forceUpdate}) => AppUpdateInfo(
    enabled: enabled,
    versionName: versionName,
    versionCode: versionCode,
    forceUpdate: forceUpdate ?? this.forceUpdate,
    downloadUrl: downloadUrl,
    changelog: changelog,
    apkSha256: apkSha256,
    sig: sig,
    apkSize: apkSize,
    payloadVersion: payloadVersion,
    signatureAlg: signatureAlg,
    keyId: keyId,
    signature: signature,
  );

  /// 验签由检查流程完成；内置安装还必须有 HTTPS 地址和完整 APK 哈希。
  bool get canInAppInstall =>
      _isHexSha256(apkSha256) && _isAllowedNetworkUri(downloadUrl);

  static bool _isHexSha256(String s) {
    if (s.length != 64) return false;
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(s);
  }

  factory AppUpdateInfo.fromJson(Map<String, dynamic> j) => AppUpdateInfo(
    enabled: _parseBool(j['enabled'], defaultValue: false),
    versionName: (j['version_name'] ?? '').toString(),
    versionCode: _parseInt(j['version_code']),
    // 必须显式解析 bool/int/string；旧写法 `!= false` 会把 int 0 当成 true
    forceUpdate: _parseBool(j['force_update'], defaultValue: true),
    downloadUrl: (j['download_url'] ?? '').toString(),
    changelog: (j['changelog'] ?? '').toString(),
    apkSha256: (j['apk_sha256'] ?? '').toString().toLowerCase().trim(),
    sig: (j['sig'] ?? '').toString().toLowerCase().trim(),
    apkSize: _parseInt(j['apk_size']),
    payloadVersion: _parseInt(j['payload_version']),
    signatureAlg: (j['signature_alg'] ?? '').toString().toLowerCase().trim(),
    keyId: (j['key_id'] ?? '').toString().trim(),
    signature: (j['signature'] ?? '').toString().trim(),
  );

  static int _parseInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? 0;
    return 0;
  }

  /// JSON 里 force_update / enabled 可能是 bool、0/1、"true"/"false"
  static bool _parseBool(dynamic v, {required bool defaultValue}) {
    if (v == null) return defaultValue;
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final s = v.toLowerCase().trim();
      if (s == 'true' || s == '1' || s == 'yes') return true;
      if (s == 'false' || s == '0' || s == 'no') return false;
    }
    return defaultValue;
  }

  bool get hasV2Envelope =>
      payloadVersion != 0 ||
      signatureAlg.isNotEmpty ||
      keyId.isNotEmpty ||
      signature.isNotEmpty;

  /// v2 字段存在时绝不降级到 HMAC，避免攻击者利用无效 v2 触发降级。
  Future<bool> verifySignature({Map<String, String>? trustedKeys}) async {
    if (hasV2Envelope) {
      if (payloadVersion != 2 ||
          signatureAlg != 'ed25519' ||
          keyId.isEmpty ||
          signature.isEmpty) {
        return false;
      }
      try {
        final keys = trustedKeys ?? _trustedUpdateKeys();
        final encodedKey = keys[keyId];
        if (encodedKey == null || encodedKey.isEmpty) return false;
        final publicBytes = base64Decode(encodedKey);
        final signatureBytes = base64Decode(signature);
        if (publicBytes.length != 32 || signatureBytes.length != 64) {
          return false;
        }
        final publicKey = cryptography.SimplePublicKey(
          publicBytes,
          type: cryptography.KeyPairType.ed25519,
        );
        return await cryptography.Ed25519().verify(
          canonicalPayload(),
          signature: cryptography.Signature(
            signatureBytes,
            publicKey: publicKey,
          ),
        );
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Operational clients require Ed25519 even if a legacy HMAC define was
  /// accidentally supplied. Keep [verifySignature] for the migration contract.
  Future<bool> verifyV2Signature({Map<String, String>? trustedKeys}) async {
    if (!hasV2Envelope) return false;
    return verifySignature(trustedKeys: trustedKeys);
  }

  List<int> canonicalPayload() {
    final out = BytesBuilder(copy: false)
      ..add(utf8.encode('ARCSHELF-UPDATE-V2\x00'));
    final values = <String, String>{
      'payload_version': payloadVersion.toString(),
      'enabled': enabled ? '1' : '0',
      'version_code': versionCode.toString(),
      'version_name': versionName,
      'force_update': forceUpdate ? '1' : '0',
      'download_url': downloadUrl,
      'changelog': changelog,
      'apk_sha256': apkSha256.toLowerCase(),
      'apk_size': apkSize.toString(),
    };
    for (final entry in values.entries) {
      final raw = utf8.encode(entry.value);
      out
        ..add(utf8.encode('${entry.key}=${raw.length}:'))
        ..add(raw)
        ..addByte(0);
    }
    return out.takeBytes();
  }

  static Map<String, String> _trustedUpdateKeys() {
    return parseTrustedEd25519Keys(_trustedUpdateKeysValue);
  }

  static bool _isAllowedNetworkUri(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority || uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.scheme == 'https') return true;
    if (!kDebugMode || uri.scheme != 'http') return false;
    return const {
      'localhost',
      '127.0.0.1',
      '10.0.2.2',
      '::1',
    }.contains(uri.host.toLowerCase());
  }
}

enum UpdateCheckFailReason {
  none,
  network,
  badPayload,
  badSignature,

  /// 证书已读出且不在白名单（重打包）— 可硬阻断
  untrustedCert,

  /// 读证书失败（通道异常）— 仅跳过更新，不锁死 APP
  certUnavailable,
  noDownload,
  alreadyLatest,
}

class UpdateCheckResult {
  const UpdateCheckResult({
    this.info,
    this.fail = UpdateCheckFailReason.none,
    this.detail = '',
    this.rawJson,
    this.metadataVerified = false,
    this.currentVersionTrusted = false,
  });

  final AppUpdateInfo? info;
  final UpdateCheckFailReason fail;
  final String detail;

  /// 服务器原始响应（仅用于诊断和兼容）。
  final Map<String, dynamic>? rawJson;
  final bool metadataVerified;

  /// True only when signed metadata verifies and the installed build is not
  /// older than the signed server build. This controls remote source/CDN use.
  final bool currentVersionTrusted;

  bool get needsUpdate => info != null;
}

/// 安全云更新：应用证书校验 + Ed25519 版本签名 + APK 整包哈希。
class UpdateService {
  UpdateService._();

  static const _security = MethodChannel('arcshelf/security');

  static Future<String?> signingCertSha256() async {
    if (!Platform.isAndroid) return null;
    try {
      final v = await _security.invokeMethod<String>('getSigningCertSha256');
      return (v ?? '').toLowerCase().trim();
    } catch (e) {
      if (kDebugMode) debugPrint('[update] cert: $e');
      return null;
    }
  }

  /// null = 读不到证书；true/false = 是否在白名单
  static Future<bool?> isSigningTrustedOrNull() async {
    if (!Platform.isAndroid) return true;
    final cert = await signingCertSha256();
    if (cert == null || cert.isEmpty) return null;
    final trustedCerts = <String>{
      if (kDebugMode) _debugCertSha256,
      ..._trustedCertSha256Csv
          .split(',')
          .map((value) => value.trim().toLowerCase())
          .where((value) => RegExp(r'^[0-9a-f]{64}$').hasMatch(value)),
    };
    final ok = trustedCerts.contains(cert);
    if (kDebugMode) debugPrint('[update] cert=$cert trusted=$ok');
    return ok;
  }

  static Future<UpdateCheckResult> checkDetailed(AppSession session) async {
    final result = await _checkDetailedImpl(session);
    return result;
  }

  static Future<UpdateCheckResult> _checkDetailedImpl(
    AppSession session,
  ) async {
    const base = _communityUpdateUrl;
    if (base.isEmpty) {
      return const UpdateCheckResult(fail: UpdateCheckFailReason.network);
    }
    if (!AppUpdateInfo._isAllowedNetworkUri(base)) {
      return const UpdateCheckResult(
        fail: UpdateCheckFailReason.network,
        detail: 'Release 版本仅允许 HTTPS 服务器地址',
      );
    }

    // 1) 证书：明确不信任才报 untrusted；读失败不锁死
    final trusted = await isSigningTrustedOrNull();
    if (trusted == false) {
      return const UpdateCheckResult(
        fail: UpdateCheckFailReason.untrustedCert,
        detail: '安装包签名不受信任，可能被篡改',
      );
    }
    if (trusted == null) {
      // 通道异常：允许继续用 APP，但不走云更新（避免装上不明包）
      return const UpdateCheckResult(
        fail: UpdateCheckFailReason.certUnavailable,
        detail: '无法读取签名证书，已跳过云更新检查',
      );
    }

    try {
      final pkg = await PackageInfo.fromPlatform();
      String? abi;
      if (Platform.isAndroid) {
        try {
          final value = await _security.invokeMethod<String>('getUpdateAbi');
          if (const {'armeabi-v7a', 'arm64-v8a', 'x86_64'}.contains(value)) {
            abi = value;
          }
        } catch (_) {
          // Older native channels keep the universal APK compatibility path.
        }
      }
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
          headers: {'Accept': 'application/json'},
          // 防止被 302 到 HTML 后当 JSON 解析
          validateStatus: (s) => s != null && s >= 200 && s < 300,
        ),
      );
      Map<String, dynamic> map;
      try {
        map = await fetchUpdateDocument(dio, base);
      } finally {
        dio.close(force: true);
      }
      if (map['architectures'] is Map) {
        final selected = (map['architectures'] as Map)[abi ?? 'arm64-v8a'];
        if (selected is! Map) {
          return const UpdateCheckResult(
            fail: UpdateCheckFailReason.noDownload,
          );
        }
        map = Map<String, dynamic>.from(selected);
      }
      final info = AppUpdateInfo.fromJson(map);
      if (info.versionCode < 1) {
        return const UpdateCheckResult(fail: UpdateCheckFailReason.badPayload);
      }
      if (info.downloadUrl.isEmpty) {
        return const UpdateCheckResult(fail: UpdateCheckFailReason.noDownload);
      }

      // Verify the complete signed release envelope before offering an update.
      final localCode = int.tryParse(pkg.buildNumber) ?? 0;
      if (kDebugMode) {
        final shaPreview = info.apkSha256.isEmpty
            ? '(none)'
            : '${info.apkSha256.substring(0, info.apkSha256.length < 12 ? info.apkSha256.length : 12)}…';
        debugPrint(
          '[update] local=$localCode(${pkg.version}) '
          'remote=${info.versionCode}(${info.versionName}) sha=$shaPreview',
        );
      }
      if (!await info.verifyV2Signature()) {
        if (kDebugMode) {
          debugPrint(
            '[update] BAD SIG alg=${info.signatureAlg} key=${info.keyId}',
          );
        }
        return const UpdateCheckResult(
          fail: UpdateCheckFailReason.badSignature,
          detail: '版本信息签名无效，已拒绝本次更新（可能被劫持或密钥不一致）',
        );
      }

      if (!info.enabled || info.versionCode <= localCode) {
        return UpdateCheckResult(
          fail: UpdateCheckFailReason.alreadyLatest,
          rawJson: map,
          metadataVerified: true,
          currentVersionTrusted: true,
        );
      }

      // Updates are optional; local books and installed plugins remain available.
      return UpdateCheckResult(
        info: info,
        rawJson: map,
        metadataVerified: true,
      );
    } on FormatException {
      return const UpdateCheckResult(fail: UpdateCheckFailReason.badPayload);
    } catch (e) {
      if (kDebugMode) debugPrint('[update] check failed: $e');
      return const UpdateCheckResult(
        fail: UpdateCheckFailReason.network,
        detail: '暂时无法连接更新服务，请检查手机网络后重试',
      );
    }
  }

  /// Both endpoints read the same repository file; neither endpoint can bypass
  /// the Ed25519 release verification. Bounded reads reject HTML and huge bodies.
  @visibleForTesting
  static Future<Map<String, dynamic>> fetchUpdateDocument(
    Dio dio,
    String url,
  ) async {
    try {
      return await _readUpdateDocument(dio, url, fallback: false);
    } catch (error) {
      final alternate = githubPublicFileFallback(url);
      if (alternate == null ||
          (error is! DioException && error is! FormatException)) {
        rethrow;
      }
      return _readUpdateDocument(dio, alternate, fallback: true);
    }
  }

  static Future<Map<String, dynamic>> _readUpdateDocument(
    Dio dio,
    String url, {
    required bool fallback,
  }) async {
    const maxBytes = 128 * 1024;
    var current = url;
    for (var hop = 0; hop <= 3; hop++) {
      if (!AppUpdateInfo._isAllowedNetworkUri(current) ||
          (Uri.parse(url).scheme == 'https' &&
              Uri.parse(current).scheme != 'https')) {
        throw const FormatException('更新信息必须通过 HTTPS 读取');
      }
      final response = await dio.get<ResponseBody>(
        current,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          headers: {
            'Accept': fallback
                ? 'application/vnd.github.raw+json'
                : 'application/json',
            'Cache-Control': 'no-cache',
          },
          validateStatus: (s) => s != null && s >= 200 && s < 400,
        ),
      );
      final body = response.data;
      if (body == null) throw const FormatException('更新信息为空');
      if (response.statusCode != 200) {
        await body.stream.listen(null).cancel();
        final location = response.headers.value('location');
        if (!const {301, 302, 303, 307, 308}.contains(response.statusCode) ||
            location == null) {
          throw const FormatException('更新信息响应无效');
        }
        current = Uri.parse(current).resolve(location).toString();
        continue;
      }
      if ((int.tryParse(response.headers.value('content-length') ?? '') ?? 0) >
          maxBytes) {
        await body.stream.listen(null).cancel();
        throw const FormatException('更新信息过大');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (chunk.length > maxBytes - bytes.length) {
          throw const FormatException('更新信息过大');
        }
        bytes.add(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('更新信息格式无效');
      }
      return decoded;
    }
    throw const FormatException('更新信息跳转次数过多');
  }

  static Future<AppUpdateInfo?> check(AppSession session) async {
    final r = await checkDetailed(session);
    return r.info;
  }

  static Future<bool> openDownload(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !AppUpdateInfo._isAllowedNetworkUri(url)) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static Future<bool> canRequestPackageInstalls() async {
    if (!Platform.isAndroid) return false;
    try {
      final v = await _security.invokeMethod<bool>('canRequestPackageInstalls');
      return v == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    await _security.invokeMethod<bool>('openInstallPermissionSettings');
  }

  /// 下载 APK，并同时校验签名元数据、文件头与整包 SHA-256。
  static Future<File> downloadAndVerify({
    required AppUpdateInfo info,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (!await info.verifyV2Signature()) {
      throw StateError('版本签名失效，拒绝下载');
    }
    if (!info.canInAppInstall) {
      throw StateError('内置安装要求 HTTPS 地址和有效 APK SHA-256');
    }

    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/arcshelf_update_v${info.versionCode}.apk';
    final out = File(path);
    if (await out.exists()) {
      await out.delete();
    }

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 15),
        followRedirects: false,
        maxRedirects: 5,
        headers: {'Accept': 'application/vnd.android.package-archive,*/*'},
      ),
    );

    Future<File> attempt(String url) =>
        deleteIncompleteApkOnFailure(out, () async {
          final response = await openSecureApkResponse(
            dio,
            url,
            cancelToken: cancelToken,
          );
          final body = response.data;
          if (body == null) throw StateError('安装包响应为空');
          await writeBoundedApkResponse(
            file: out,
            stream: body.stream,
            expectedSize: info.apkSize,
            announcedSize:
                int.tryParse(response.headers.value('content-length') ?? '') ??
                -1,
            onProgress: onProgress,
            cancelToken: cancelToken,
          );
          return verifyDownloadedApk(
            out,
            info.apkSha256,
            expectedSize: info.apkSize,
          );
        });
    try {
      return await attempt(info.downloadUrl);
    } finally {
      dio.close(force: true);
    }
  }

  static const maxApkBytes = 512 * 1024 * 1024;

  /// A signed APK hash remains authoritative across mirrors. Redirects may
  /// change hosts, but cannot downgrade TLS or carry any account credential.
  @visibleForTesting
  static Future<Response<ResponseBody>> openSecureApkResponse(
    Dio dio,
    String url, {
    CancelToken? cancelToken,
  }) async {
    var current = url;
    for (var redirects = 0; redirects <= 5; redirects++) {
      if (!AppUpdateInfo._isAllowedNetworkUri(current)) {
        throw StateError('安装包下载跳转必须使用 HTTPS');
      }
      final response = await dio.get<ResponseBody>(
        current,
        cancelToken: cancelToken,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(minutes: 15),
          validateStatus: (s) => s != null && s >= 200 && s < 400,
        ),
      );
      if (response.statusCode == 200) return response;
      await response.data?.stream.listen(null).cancel();
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        throw StateError('安装包下载响应无效');
      }
      final location = response.headers.value('location');
      if (location == null || location.isEmpty) {
        throw StateError('安装包下载跳转地址为空');
      }
      current = Uri.parse(current).resolve(location).toString();
    }
    throw StateError('安装包下载跳转次数过多');
  }

  /// Check before each disk write, with one chunk in flight. A signed positive
  /// size is exact; older size=0 metadata still has the absolute native limit.
  @visibleForTesting
  static Future<File> writeBoundedApkResponse({
    required File file,
    required Stream<List<int>> stream,
    int expectedSize = 0,
    int announcedSize = -1,
    int maxBytes = maxApkBytes,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) => deleteIncompleteApkOnFailure(file, () async {
    StreamIterator<List<int>>? input;
    RandomAccessFile? output;
    try {
      if (maxBytes < 1 ||
          maxBytes > maxApkBytes ||
          expectedSize < 0 ||
          expectedSize > maxBytes ||
          announcedSize > maxBytes ||
          (expectedSize > 0 && announcedSize > expectedSize)) {
        // StreamIterator subscribes lazily; explicitly cancel an invalid
        // response so a rejected Content-Length cannot leave it open.
        await stream.listen(null).cancel();
        throw StateError('安装包大小无效或超过允许上限');
      }
      final limit = expectedSize > 0 ? expectedSize : maxBytes;
      var received = 0;
      try {
        output = await file.open(mode: FileMode.write);
      } catch (_) {
        await stream.listen(null).cancel();
        rethrow;
      }
      input = StreamIterator<List<int>>(stream);
      while (await input.moveNext()) {
        if (cancelToken?.cancelError case final error?) throw error;
        final chunk = input.current;
        if (chunk.length > limit - received) {
          throw StateError('安装包下载超过声明大小或允许上限');
        }
        await output.writeFrom(chunk);
        received += chunk.length;
        onProgress?.call(
          received,
          expectedSize > 0 ? expectedSize : announcedSize,
        );
      }
      if (cancelToken?.cancelError case final error?) throw error;
      if (expectedSize > 0 && received != expectedSize) {
        throw StateError('安装包实际大小与已签名版本信息不一致');
      }
      return file;
    } finally {
      try {
        await input?.cancel();
      } finally {
        await output?.close();
      }
    }
  });

  /// 网络取消、下载异常和验包异常统一清理目标文件。
  @visibleForTesting
  static Future<T> deleteIncompleteApkOnFailure<T>(
    File file,
    Future<T> Function() operation,
  ) async {
    try {
      return await operation();
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  /// 验证下载文件；任何失败都会删除文件，避免残留可被误安装的 APK。
  static Future<File> verifyDownloadedApk(
    File file,
    String expectedSha256, {
    int expectedSize = 0,
  }) async {
    try {
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedSha256) ||
          !await file.exists() ||
          expectedSize < 0 ||
          await file.length() < 1024 ||
          await file.length() > maxApkBytes ||
          (expectedSize > 0 && await file.length() != expectedSize)) {
        throw StateError('下载文件无效或过小');
      }
      final header = await file.openRead(0, 4).first;
      if (header.length < 4 ||
          header[0] != 0x50 ||
          header[1] != 0x4b ||
          header[2] != 0x03 ||
          header[3] != 0x04) {
        throw StateError('下载内容不是合法 APK（文件头校验失败）');
      }
      final actualSha = (await sha256.bind(file.openRead()).first).toString();
      if (actualSha != expectedSha256) {
        throw StateError('APK SHA-256 校验失败');
      }
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  /// 验包通过后调系统安装器（系统还会校验签名是否与已装应用一致）
  static Future<void> installVerifiedApk(File file) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('仅 Android 支持安装');
    }
    if (!await file.exists()) {
      throw StateError('安装包不存在');
    }
    // 路径必须在本应用缓存/文件目录，防止任意路径安装
    final abs = file.absolute.path;
    final tmp = (await getTemporaryDirectory()).absolute.path;
    final support = (await getApplicationSupportDirectory()).absolute.path;
    final okPrefix =
        abs == tmp ||
        p.isWithin(tmp, abs) ||
        abs == support ||
        p.isWithin(support, abs);
    if (!okPrefix) {
      throw StateError('安装路径不受信任');
    }
    await _security.invokeMethod<bool>('installApk', {'path': abs});
  }

  /// 弹出系统文件选择器，让用户选已下载的 APK 安装
  ///
  /// 适用于网盘 / 浏览器下载场景：用户自行下载 APK 到本地后，
  /// 通过此入口选择文件安装，系统安装器会校验签名一致性。
  static Future<void> pickAndInstallApk() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('仅 Android 支持安装');
    }
    await _security.invokeMethod<bool>('pickAndInstallApk');
  }
}
