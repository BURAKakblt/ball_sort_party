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
    expect(AdConfig.isSampleUnit(config.bannerUnitId!), isTrue);
    for (final placement in ['coins50', 'extraLife', 'rescue']) {
      expect(
        AdConfig.isSampleUnit(config.rewardedUnitIdFor(placement)!),
        isTrue,
      );
    }
  });

  group('AdConfig.resolve', () {
    AdConfig resolve({
      String appEnv = 'dev',
      String adEnv = '',
      bool adsDisabled = false,
      bool release = false,
      bool testApp = false,
      bool ios = true,
      String prod = '',
    }) => AdConfig.resolve(
      appEnv: appEnv,
      adEnv: adEnv,
      adsDisabled: adsDisabled,
      releaseBuild: release,
      isolatedTestApp: testApp,
      ios: ios,
      prodBanner: prod.isEmpty ? '' : '$prod/1',
      prodCoins: prod.isEmpty ? '' : '$prod/2',
      prodLife: prod.isEmpty ? '' : '$prod/3',
      prodRescue: prod.isEmpty ? '' : '$prod/4',
    );

    const realPublisher = 'ca-app-pub-6834002812730182';

    test('iOS uses the official iOS sample units (not the Android ones)', () {
      final c = resolve();
      expect(c.bannerUnitId, 'ca-app-pub-3940256099942544/2934735716');
      expect(
        c.rewardedUnitIdFor('coins50'),
        'ca-app-pub-3940256099942544/1712485313',
      );
      expect(
        c.rewardedUnitIdFor('extraLife'),
        'ca-app-pub-3940256099942544/1712485313',
      );
      expect(
        c.rewardedUnitIdFor('rescue'),
        'ca-app-pub-3940256099942544/1712485313',
      );
    });

    test('Android keeps the Android sample units', () {
      final c = resolve(ios: false);
      expect(c.bannerUnitId, 'ca-app-pub-3940256099942544/6300978111');
      expect(c.rewardedUnitId, 'ca-app-pub-3940256099942544/5224354917');
    });

    test('ADS_DISABLED=1 always wins', () {
      expect(resolve(adsDisabled: true).enabled, isFalse);
      expect(
        resolve(
          adsDisabled: true,
          adEnv: 'test',
          release: true,
          testApp: true,
        ).enabled,
        isFalse,
      );
      expect(
        resolve(adsDisabled: true, appEnv: 'prod', prod: realPublisher).enabled,
        isFalse,
      );
    });

    test('a release build never defaults to sample ads', () {
      expect(resolve(release: true).enabled, isFalse);
      expect(
        resolve(release: true, appEnv: 'prod').enabled,
        isFalse,
        reason: 'no prod IDs',
      );
    });

    test('AD_ENV=test works in release only for the isolated test app', () {
      final testApp = resolve(
        release: true,
        testApp: true,
        adEnv: 'test',
        appEnv: 'prod',
      );
      expect(testApp.environment, AdEnvironment.development);
      expect(testApp.bannerUnitId, AdConfig.iosSampleBanner);
      expect(
        resolve(
          release: true,
          adEnv: 'test',
          appEnv: 'prod',
          prod: realPublisher,
        ).enabled,
        isFalse,
        reason: 'the store app must not request sample ads',
      );
    });

    test('AD_ENV=test is independent of APP_ENV/FIREBASE_ENV and never mixes in prod units', () {
      final c = resolve(
        release: true,
        testApp: true,
        adEnv: 'test',
        appEnv: 'prod',
        prod: realPublisher,
      );
      for (final id in [
        c.bannerUnitId,
        ...['coins50', 'extraLife', 'rescue'].map(c.rewardedUnitIdFor),
      ]) {
        expect(AdConfig.isSampleUnit(id!), isTrue, reason: id);
      }
    });

    test('an unknown AD_ENV disables ads instead of guessing', () {
      expect(resolve(adEnv: 'tset').enabled, isFalse);
    });

    test(
      'production requires all four real units and rejects sample units',
      () {
        final ok = resolve(release: true, appEnv: 'prod', prod: realPublisher);
        expect(ok.environment, AdEnvironment.production);
        expect(ok.rewardedUnitIdFor('rescue'), '$realPublisher/4');
        expect(
          resolve(
            release: true,
            appEnv: 'prod',
            prod: AdConfig.samplePublisher,
          ).enabled,
          isFalse,
        );
      },
    );
  });

  test('test app build script enables only Google sample ads, never prod', () {
    final script = File('tool/build_ios_test_app.sh').readAsStringSync();
    expect(script, contains('--dart-define=AD_ENV=test'));
    expect(script, contains('ca-app-pub-3940256099942544~1458002511'));
    expect(script, isNot(contains('6834002812730182')));
  });

  test('Info.plist carries Google SKAdNetwork identifiers', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<key>SKAdNetworkItems</key>'));
    expect(plist, contains('cstr6suwn9.skadnetwork'));
    expect(RegExp(r'\.skadnetwork</string>').allMatches(plist).length, 50);
  });

  test('Xcode release guard allows sample App ID only for the test bundle', () {
    final project = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    expect(project, contains('isolated-ad-test'));
    expect(project, contains('com.ballsortparty.ballSortParty.test'));
  });

  test('Xcode production guard requires the embedded PROD Firebase plist', () {
    final project = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    expect(project, contains('Production archive must embed the PROD'));
    expect(project, contains('ball-sort-party-prod'));
  });

  test('release script verifies a store build without uploading it', () {
    final script = File('tool/build_ios_release.sh').readAsStringSync();
    expect(script, contains('ADS_DISABLED=0'));
    expect(script, contains('ca-app-pub-3940256099942544*'));
    expect(script, contains('Apple Distribution: '));
    expect(script, isNot(contains('altool')));
    expect(script, isNot(contains('upload-app')));
    expect(script, contains('<key>destination</key><string>export</string>'));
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
