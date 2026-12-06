import 'package:arcshelf/services/device_conditions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const healthy = DeviceConditionsSnapshot(
    connected: true,
    wifi: true,
    metered: false,
    batteryPercent: 80,
    charging: false,
    availableBytes: 2 * 1024 * 1024 * 1024,
  );

  test('healthy device conditions allow a download', () {
    expect(
      evaluateDownloadPolicy(
        healthy,
        wifiOnly: true,
        minimumBatteryPercent: 15,
        minimumFreeMegabytes: 512,
      ),
      isNull,
    );
  });

  test('network, battery and free-space policies fail closed', () {
    expect(
      evaluateDownloadPolicy(
        const DeviceConditionsSnapshot(
          connected: true,
          wifi: false,
          metered: true,
          batteryPercent: 80,
          charging: false,
          availableBytes: 2 * 1024 * 1024 * 1024,
        ),
        wifiOnly: true,
        minimumBatteryPercent: 15,
        minimumFreeMegabytes: 512,
      ),
      contains('Wi-Fi'),
    );
    expect(
      evaluateDownloadPolicy(
        const DeviceConditionsSnapshot(
          connected: true,
          wifi: true,
          metered: false,
          batteryPercent: 5,
          charging: false,
          availableBytes: 2 * 1024 * 1024 * 1024,
        ),
        wifiOnly: false,
        minimumBatteryPercent: 15,
        minimumFreeMegabytes: 512,
      ),
      contains('电量'),
    );
    expect(
      evaluateDownloadPolicy(
        const DeviceConditionsSnapshot(
          connected: true,
          wifi: true,
          metered: false,
          batteryPercent: 5,
          charging: true,
          availableBytes: 100 * 1024 * 1024,
        ),
        wifiOnly: false,
        minimumBatteryPercent: 15,
        minimumFreeMegabytes: 512,
      ),
      contains('空间'),
    );
  });
}
