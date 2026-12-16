import 'package:flutter/foundation.dart';

abstract final class BuildIdentity {
  static const sourceCommit = String.fromEnvironment(
    'BSP_GIT_COMMIT',
    defaultValue: 'unknown',
  );
  static const appEnv = String.fromEnvironment('APP_ENV', defaultValue: 'dev');
  static const adsDisabled =
      String.fromEnvironment('ADS_DISABLED', defaultValue: '0') == '1';

  static void trace() {
    if (kReleaseMode) return;
    debugPrint(
      '[build] commit=$sourceCommit env=$appEnv adsDisabled=$adsDisabled',
    );
  }
}
