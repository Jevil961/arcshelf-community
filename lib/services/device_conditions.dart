import 'package:flutter/services.dart';

import '../core/session.dart';

class DeviceConditionsSnapshot {
  const DeviceConditionsSnapshot({
    required this.connected,
    required this.wifi,
    required this.metered,
    required this.batteryPercent,
    required this.charging,
    required this.availableBytes,
    this.lowRam = false,
  });

  factory DeviceConditionsSnapshot.fromMap(Map<Object?, Object?> map) =>
      DeviceConditionsSnapshot(
        connected: map['connected'] == true,
        wifi: map['wifi'] == true,
        metered: map['metered'] == true,
        batteryPercent: (map['batteryPercent'] as num?)?.toInt() ?? -1,
        charging: map['charging'] == true,
        availableBytes: (map['availableBytes'] as num?)?.toInt() ?? -1,
        lowRam: map['lowRam'] == true,
      );

  final bool connected;
  final bool wifi;
  final bool metered;
  final int batteryPercent;
  final bool charging;
  final int availableBytes;
  final bool lowRam;
}

class DownloadPolicyException implements Exception {
  const DownloadPolicyException(this.message);
  final String message;

  @override
  String toString() => message;
}

String? evaluateDownloadPolicy(
  DeviceConditionsSnapshot snapshot, {
  required bool wifiOnly,
  required int minimumBatteryPercent,
  required int minimumFreeMegabytes,
}) {
  if (!snapshot.connected) return '当前没有网络，下载已暂停';
  if (wifiOnly && !snapshot.wifi) return '设置为仅 Wi-Fi 下载，请连接 Wi-Fi 后继续';
  if (!snapshot.charging &&
      snapshot.batteryPercent >= 0 &&
      snapshot.batteryPercent < minimumBatteryPercent) {
    return '电量低于 $minimumBatteryPercent%，充电后或调整设置再继续';
  }
  final minimumBytes = minimumFreeMegabytes * 1024 * 1024;
  if (snapshot.availableBytes >= 0 && snapshot.availableBytes < minimumBytes) {
    return '可用空间不足 $minimumFreeMegabytes MB，请清理存储后继续';
  }
  return null;
}

class DeviceConditions {
  DeviceConditions._();

  static const _channel = MethodChannel('arcshelf/device_conditions');

  static Future<DeviceConditionsSnapshot> current({String path = ''}) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'getConditions',
      {'path': path},
    );
    if (map == null) throw const DownloadPolicyException('无法读取设备下载条件');
    return DeviceConditionsSnapshot.fromMap(map);
  }

  static Future<void> ensureDownloadAllowed(AppSession session) async {
    final snapshot = await current(path: session.downloadPath);
    final error = evaluateDownloadPolicy(
      snapshot,
      wifiOnly: session.downloadWifiOnly,
      minimumBatteryPercent: session.downloadMinBattery,
      minimumFreeMegabytes: session.downloadMinFreeMb,
    );
    if (error != null) throw DownloadPolicyException(error);
  }
}
