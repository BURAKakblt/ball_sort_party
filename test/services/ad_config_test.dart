import 'dart:io';

import 'package:ball_sort_party/services/ad_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS technical beta has a valid non-placeholder AdMob App ID', () {
    final releaseConfig = File('ios/Flutter/Release.xcconfig').readAsStringSync();
    expect(
      releaseConfig,
      contains('ADMOB_APP_ID=ca-app-pub-3940256099942544~1458002511'),
    );
    expect(releaseConfig, isNot(contains('__MISSING_PROD_ADMOB_APP_ID__')));
  });

  test('build-time ad switch is reflected in runtime config', () {
    const disabledAtBuild = String.fromEnvironment('ADS_DISABLED') == '1';
    final config = AdConfig.fromEnvironment();

    if (disabledAtBuild) {
      expect(config.enabled, isFalse);
      expect(config.bannerUnitId, isNull);
      expect(config.rewardedUnitId, isNull);
      return;
    }

    expect(config.environment, AdEnvironment.development);
    expect(config.enabled, isTrue);
  });

  test('development config uses only Google sample units', () {
    const disabledAtBuild = String.fromEnvironment('ADS_DISABLED') == '1';
    if (disabledAtBuild) return;

    final config = AdConfig.fromEnvironment();
    expect(config.environment, AdEnvironment.development);
    expect(config.bannerUnitId, 'ca-app-pub-3940256099942544/6300978111');
    expect(config.rewardedUnitId, 'ca-app-pub-3940256099942544/5224354917');
  });
}
