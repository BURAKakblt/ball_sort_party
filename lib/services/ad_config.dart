import 'package:flutter/foundation.dart';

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

  factory AdConfig.fromEnvironment() {
    const requested = String.fromEnvironment('APP_ENV', defaultValue: 'dev');
    const adsDisabled = String.fromEnvironment('ADS_DISABLED') == '1';
    const prodBanner = String.fromEnvironment('ADMOB_BANNER_UNIT_ID');
    const prodCoins = String.fromEnvironment('ADMOB_REWARDED_COINS_UNIT_ID');
    const prodLife = String.fromEnvironment('ADMOB_REWARDED_LIFE_UNIT_ID');
    const prodRescue = String.fromEnvironment('ADMOB_REWARDED_RESCUE_UNIT_ID');
    const devices = String.fromEnvironment('ADMOB_TEST_DEVICE_IDS');
    final production = requested == 'prod';

    if (adsDisabled) return AdConfig.disabled;

    // Never select Google test IDs in a release artifact.
    if (kReleaseMode && !production) {
      return const AdConfig._(
        environment: AdEnvironment.unconfigured,
        bannerUnitId: null,
        rewardedCoinsUnitId: null,
        rewardedLifeUnitId: null,
        rewardedRescueUnitId: null,
        testDeviceIds: [],
      );
    }
    if (production) {
      final hasProductionIds =
          prodBanner.isNotEmpty &&
          prodCoins.isNotEmpty &&
          prodLife.isNotEmpty &&
          prodRescue.isNotEmpty;
      return AdConfig._(
        environment: hasProductionIds
            ? AdEnvironment.production
            : AdEnvironment.unconfigured,
        bannerUnitId: prodBanner.isEmpty ? null : prodBanner,
        rewardedCoinsUnitId: prodCoins.isEmpty ? null : prodCoins,
        rewardedLifeUnitId: prodLife.isEmpty ? null : prodLife,
        rewardedRescueUnitId: prodRescue.isEmpty ? null : prodRescue,
        testDeviceIds: devices
            .split(',')
            .map((v) => v.trim())
            .where((v) => v.isNotEmpty)
            .toList(growable: false),
      );
    }
    return const AdConfig._(
      environment: AdEnvironment.development,
      // Official Google sample ad unit IDs. They must never be used in PROD.
      bannerUnitId: 'ca-app-pub-3940256099942544/6300978111',
      rewardedCoinsUnitId: 'ca-app-pub-3940256099942544/5224354917',
      rewardedLifeUnitId: 'ca-app-pub-3940256099942544/5224354917',
      rewardedRescueUnitId: 'ca-app-pub-3940256099942544/5224354917',
      testDeviceIds: [],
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
