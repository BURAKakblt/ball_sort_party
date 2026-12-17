import 'package:flutter/foundation.dart';

abstract final class BuildIdentity {
  static const sourceCommit = String.fromEnvironment(
    'BSP_GIT_COMMIT',
    defaultValue: 'unknown',
  );
  static const appEnv = String.fromEnvironment('APP_ENV', defaultValue: 'dev');
  static const adsDisabled =
      String.fromEnvironment('ADS_DISABLED', defaultValue: '0') == '1';

  /// Only the isolated physical-device test target supplies these defines.
  /// Keeping the check compile-time means the diagnostic card is absent from
  /// the normal app and every App Store release build.
  static const testBundleId =
      String.fromEnvironment('BSP_TEST_BUNDLE_ID', defaultValue: '');
  static const isIsolatedTestApp =
      String.fromEnvironment('BSP_TEST_APP', defaultValue: '0') == '1' &&
      testBundleId == 'com.ballsortparty.ballSortParty.test';

  static void trace() {
    if (kReleaseMode) return;
    debugPrint(
      '[build] commit=$sourceCommit env=$appEnv adsDisabled=$adsDisabled',
    );
  }
}
