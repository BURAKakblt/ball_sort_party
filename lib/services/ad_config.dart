import 'package:flutter/foundation.dart';

import '../build_identity.dart';

/// Build-time advertising and public-link configuration.
///
/// Debug/profile builds deliberately use Google's documented sample units. A
/// release build is *off* until `APP_ENV=prod` and every production value is
/// supplied with `--dart-define`; this makes accidentally shipping test ads
/// impossible.
class AdConfig {
  const AdConfig._({
    required this.environment,
    required this.bannerUnitId,
    required this.rewardedCoinsUnitId,
    required this.rewardedLifeUnitId,
    required this.rewardedRescueUnitId,
    required this.testDeviceIds,
  });

  factory AdConfig.fromEnvironment() => resolve(
    appEnv: const String.fromEnvironment('APP_ENV', defaultValue: 'dev'),
    adEnv: const String.fromEnvironment('AD_ENV'),
    adsDisabled: const String.fromEnvironment('ADS_DISABLED') == '1',
    releaseBuild: kReleaseMode,
    isolatedTestApp: BuildIdentity.isIsolatedTestApp,
    ios: defaultTargetPlatform == TargetPlatform.iOS,
    prodBanner: const String.fromEnvironment('ADMOB_BANNER_UNIT_ID'),
    prodCoins: const String.fromEnvironment('ADMOB_REWARDED_COINS_UNIT_ID'),
    prodLife: const String.fromEnvironment('ADMOB_REWARDED_LIFE_UNIT_ID'),
    prodRescue: const String.fromEnvironment('ADMOB_REWARDED_RESCUE_UNIT_ID'),
    testDevices: const String.fromEnvironment('ADMOB_TEST_DEVICE_IDS'),
  );

  /// Pure selection logic behind [fromEnvironment], testable for every build
  /// flavour. Rules:
  /// - `ADS_DISABLED=1` always wins.
  /// - `AD_ENV=test` selects Google's sample units; in a release artifact only
  ///   the isolated test app (`com.ballsortparty.ballSortParty.test`) may use
  ///   it, independent of `APP_ENV`/`FIREBASE_ENV`.
  /// - Other release builds need `APP_ENV=prod` plus all four production
  ///   units; sample units are never accepted as production units.
  /// - Debug/profile builds default to the sample units.
  static AdConfig resolve({
    required String appEnv,
    required String adEnv,
    required bool adsDisabled,
    required bool releaseBuild,
    required bool isolatedTestApp,
    required bool ios,
    String prodBanner = '',
    String prodCoins = '',
    String prodLife = '',
    String prodRescue = '',
    String testDevices = '',
  }) {
    if (adsDisabled) return disabled;
    if (adEnv.isNotEmpty && adEnv != 'test') return disabled;
    final devices = testDevices
        .split(',')
        .map((v) => v.trim())
        .where((v) => v.isNotEmpty)
        .toList(growable: false);
    if (adEnv == 'test') {
      // A release artifact other than the isolated test app must never
      // request sample ads (e.g. a mistyped production archive command).
      if (releaseBuild && !isolatedTestApp) return disabled;
      return _sample(ios, devices);
    }
    if (appEnv == 'prod') {
      final ids = [prodBanner, prodCoins, prodLife, prodRescue];
      final valid = ids.every((id) => id.isNotEmpty && !isSampleUnit(id));
      if (!valid) return disabled;
      return AdConfig._(
        environment: AdEnvironment.production,
        bannerUnitId: prodBanner,
        rewardedCoinsUnitId: prodCoins,
        rewardedLifeUnitId: prodLife,
        rewardedRescueUnitId: prodRescue,
        testDeviceIds: devices,
      );
    }
    // Never select Google sample IDs in a release artifact by default.
    if (releaseBuild) return disabled;
    return _sample(ios, devices);
  }

  /// Google's publisher ID for its documented sample App IDs and ad units.
  static const samplePublisher = 'ca-app-pub-3940256099942544';

  static bool isSampleUnit(String id) => id.startsWith(samplePublisher);

  /// Official sample units. iOS and Android use different unit IDs; an
  /// Android unit requested by the iOS SDK never fills.
  static const iosSampleBanner = 'ca-app-pub-3940256099942544/2934735716';
  static const iosSampleRewarded = 'ca-app-pub-3940256099942544/1712485313';
  static const androidSampleBanner = 'ca-app-pub-3940256099942544/6300978111';
  static const androidSampleRewarded = 'ca-app-pub-3940256099942544/5224354917';

  static AdConfig _sample(bool ios, List<String> devices) {
    final rewarded = ios ? iosSampleRewarded : androidSampleRewarded;
    return AdConfig._(
      environment: AdEnvironment.development,
      bannerUnitId: ios ? iosSampleBanner : androidSampleBanner,
      rewardedCoinsUnitId: rewarded,
      rewardedLifeUnitId: rewarded,
      rewardedRescueUnitId: rewarded,
      testDeviceIds: devices,
    );
  }

  final AdEnvironment environment;
  final String? bannerUnitId;
  final String? rewardedCoinsUnitId;
  final String? rewardedLifeUnitId;
  final String? rewardedRescueUnitId;
  final List<String> testDeviceIds;

  /// Backwards-compatible alias for callers that only need a rewarded ID.
  String? get rewardedUnitId => rewardedCoinsUnitId;

  String? rewardedUnitIdFor(String placement) => switch (placement) {
    'coins50' => rewardedCoinsUnitId,
    'extraLife' => rewardedLifeUnitId,
    'rescue' => rewardedRescueUnitId,
    _ => null,
  };

  static const disabled = AdConfig._(
    environment: AdEnvironment.unconfigured,
    bannerUnitId: null,
    rewardedCoinsUnitId: null,
    rewardedLifeUnitId: null,
    rewardedRescueUnitId: null,
    testDeviceIds: [],
  );

  bool get enabled => environment != AdEnvironment.unconfigured;
  bool get isProduction => environment == AdEnvironment.production;
}

enum AdEnvironment { development, production, unconfigured }

/// The published URLs are the safe defaults for release/settings builds.
/// Build-time defines may override them for a branded deployment, but an
/// omitted define must not leave a published App Store build with dead links.
class PublicLinks {
  const PublicLinks._({this.privacyPolicy, this.support});

  factory PublicLinks.fromEnvironment() {
    const privacy = String.fromEnvironment(
      'PRIVACY_POLICY_URL',
      defaultValue: 'https://ball-sort-party-prod.web.app/privacy',
    );
    const support = String.fromEnvironment(
      'SUPPORT_URL',
      defaultValue: 'https://ball-sort-party-prod.web.app/support',
    );
    return PublicLinks._(
      privacyPolicy: privacy.isEmpty ? null : privacy,
      support: support.isEmpty ? null : support,
    );
  }

  final String? privacyPolicy;
  final String? support;
}
