import 'dart:io';

import 'package:ball_sort_party/services/ad_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS bundle declares Turkish as its default supported locale', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      contains('<key>CFBundleDevelopmentRegion</key>\n\t<string>tr</string>'),
    );
    expect(plist, contains('<key>CFBundleLocalizations</key>'));
    expect(plist, contains('<string>tr</string>'));
  });

  test(
    'published privacy and support URLs are available without dart-defines',
    () {
      final links = PublicLinks.fromEnvironment();
      expect(
        links.privacyPolicy,
        'https://ball-sort-party-prod.web.app/privacy',
      );
      expect(links.support, 'https://ball-sort-party-prod.web.app/support');
    },
  );

  test('iOS technical beta has a valid non-placeholder AdMob App ID', () {
    final releaseConfig = File('ios/Flutter/Release.xcconfig')
        .readAsStringSync();
    expect(
      releaseConfig,
      contains('ADMOB_APP_ID=ca-app-pub-3940256099942544~1458002511'),
    );
    expect(releaseConfig, isNot(contains('__MISSING_PROD_ADMOB_APP_ID__')));
  });

  test('debug device test configuration uses only Google sample App ID', () {
    final debugConfig = File('ios/Flutter/Debug.xcconfig').readAsStringSync();
    expect(debugConfig, contains('BSP_BUILD_ENV=ad-test'));
    expect(
      debugConfig,
      contains('ADMOB_APP_ID=ca-app-pub-3940256099942544~1458002511'),
    );
    expect(debugConfig, isNot(contains('6834002812730182')));
  });

  test('production example contains the supplied iOS AdMob IDs', () {
    final production = File('ios/Flutter/Prod.xcconfig.example')
        .readAsStringSync();
    expect(
      production,
      contains('ADMOB_APP_ID=ca-app-pub-6834002812730182~5121458873'),
    );
    expect(
      production,
      contains('ADMOB_BANNER_UNIT_ID=ca-app-pub-6834002812730182/4682475170'),
    );
    expect(
      production,
      contains(
        'ADMOB_REWARDED_COINS_UNIT_ID=ca-app-pub-6834002812730182/1238054181',
      ),
    );
    expect(
      production,
      contains(
        'ADMOB_REWARDED_LIFE_UNIT_ID=ca-app-pub-6834002812730182/7230736565',
      ),
    );
    expect(
      production,
      contains(
        'ADMOB_REWARDED_RESCUE_UNIT_ID=ca-app-pub-6834002812730182/6925495130',
      ),
    );
    expect(production, isNot(contains('3940256099942544')));
  });

  test('build-time ad switch is reflected in runtime config', () {
    const disabledAtBuild = String.fromEnvironment('ADS_DISABLED') == '1';
    const productionAtBuild = String.fromEnvironment('APP_ENV') == 'prod';
    final config = AdConfig.fromEnvironment();

    if (disabledAtBuild) {
      expect(config.enabled, isFalse);
      expect(config.bannerUnitId, isNull);
      expect(config.rewardedUnitId, isNull);
      return;
    }

    if (productionAtBuild) {
      expect(config.environment, AdEnvironment.production);
      return;
    }

    expect(config.environment, AdEnvironment.development);
    expect(config.enabled, isTrue);
  });

  test('development config uses only Google sample units', () {
    const disabledAtBuild = String.fromEnvironment('ADS_DISABLED') == '1';
    const productionAtBuild = String.fromEnvironment('APP_ENV') == 'prod';
    if (disabledAtBuild || productionAtBuild) return;

    final config = AdConfig.fromEnvironment();
    expect(config.environment, AdEnvironment.development);
    expect(config.bannerUnitId, 'ca-app-pub-3940256099942544/6300978111');
    expect(config.rewardedUnitId, 'ca-app-pub-3940256099942544/5224354917');
    expect(config.rewardedUnitIdFor('coins50'), config.rewardedUnitId);
    expect(config.rewardedUnitIdFor('extraLife'), config.rewardedUnitId);
    expect(config.rewardedUnitIdFor('rescue'), config.rewardedUnitId);
  });

  test('production dart-defines select every supplied unit separately', () {
    const appEnv = String.fromEnvironment('APP_ENV');
    if (appEnv != 'prod') return;
    final config = AdConfig.fromEnvironment();
    expect(config.environment, AdEnvironment.production);
    expect(config.bannerUnitId, 'ca-app-pub-6834002812730182/4682475170');
    expect(
      config.rewardedUnitIdFor('coins50'),
      'ca-app-pub-6834002812730182/1238054181',
    );
    expect(
      config.rewardedUnitIdFor('extraLife'),
      'ca-app-pub-6834002812730182/7230736565',
    );
    expect(
      config.rewardedUnitIdFor('rescue'),
      'ca-app-pub-6834002812730182/6925495130',
    );
  });
}
