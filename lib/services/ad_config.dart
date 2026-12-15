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
    required this.rewardedUnitId,
    required this.testDeviceIds,
  });

  factory AdConfig.fromEnvironment() {
    const requested = String.fromEnvironment('APP_ENV', defaultValue: 'dev');
    const adsDisabled = String.fromEnvironment('ADS_DISABLED') == '1';
    const prodBanner = String.fromEnvironment('ADMOB_BANNER_UNIT_ID');
    const prodRewarded = String.fromEnvironment('ADMOB_REWARDED_UNIT_ID');
    const devices = String.fromEnvironment('ADMOB_TEST_DEVICE_IDS');
    final production = requested == 'prod';

    if (adsDisabled) return AdConfig.disabled;

    // Never select Google test IDs in a release artifact.
    if (kReleaseMode && !production) {
      return const AdConfig._(
        environment: AdEnvironment.unconfigured,
        bannerUnitId: null,
        rewardedUnitId: null,
        testDeviceIds: [],
      );
    }
    if (production) {
      return AdConfig._(
        environment: prodBanner.isNotEmpty && prodRewarded.isNotEmpty
            ? AdEnvironment.production
            : AdEnvironment.unconfigured,
        bannerUnitId: prodBanner.isEmpty ? null : prodBanner,
        rewardedUnitId: prodRewarded.isEmpty ? null : prodRewarded,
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
      rewardedUnitId: 'ca-app-pub-3940256099942544/5224354917',
      testDeviceIds: [],
    );
  }

  final AdEnvironment environment;
  final String? bannerUnitId;
  final String? rewardedUnitId;
  final List<String> testDeviceIds;

  static const disabled = AdConfig._(
    environment: AdEnvironment.unconfigured,
    bannerUnitId: null,
    rewardedUnitId: null,
    testDeviceIds: [],
  );

  bool get enabled => environment != AdEnvironment.unconfigured;
  bool get isProduction => environment == AdEnvironment.production;
}

enum AdEnvironment { development, production, unconfigured }

/// Links are deliberately nullable: an absent production URL is represented
/// as unavailable in the UI, never as a made-up destination.
class PublicLinks {
  const PublicLinks._({this.privacyPolicy, this.support});

  factory PublicLinks.fromEnvironment() {
    const privacy = String.fromEnvironment('PRIVACY_POLICY_URL');
    const support = String.fromEnvironment('SUPPORT_URL');
    return PublicLinks._(
      privacyPolicy: privacy.isEmpty ? null : privacy,
      support: support.isEmpty ? null : support,
    );
  }

  final String? privacyPolicy;
  final String? support;
}
