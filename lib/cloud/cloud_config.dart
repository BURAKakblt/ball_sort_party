import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';

/// How the app talks to Firebase. Chosen at build time:
///   flutter run --dart-define=CLOUD=emulator   (local Emulator Suite)
///   flutter run --dart-define=CLOUD=off        (force offline-only)
///   default (CLOUD=auto)                       (real project if configured)
enum CloudMode { auto, emulator, off }

/// Firebase project selection is explicit at build time. A production build
/// must never fall back to the checked-in DEV options when its PROD options
/// are missing or malformed.
enum FirebaseEnvironment { dev, prod, invalid }

class CloudConfig {
  const CloudConfig({
    required this.mode,
    required this.emulatorHost,
    required this.releaseBuild,
    this.firebaseEnvironment = FirebaseEnvironment.dev,
    this.productionOptions,
    this.appCheckDebugToken,
  });

  factory CloudConfig.fromEnvironment() {
    const raw = String.fromEnvironment('CLOUD', defaultValue: 'auto');
    const host = String.fromEnvironment('CLOUD_EMULATOR_HOST');
    const debugToken = String.fromEnvironment('APP_CHECK_DEBUG_TOKEN');
    const firebaseEnv = String.fromEnvironment(
      'FIREBASE_ENV',
      defaultValue: 'dev',
    );
    const prodApiKey = String.fromEnvironment('FIREBASE_PROD_API_KEY');
    const prodAppId = String.fromEnvironment('FIREBASE_PROD_APP_ID');
    const prodSenderId = String.fromEnvironment(
      'FIREBASE_PROD_MESSAGING_SENDER_ID',
    );
    const prodProjectId = String.fromEnvironment('FIREBASE_PROD_PROJECT_ID');
    const prodStorageBucket = String.fromEnvironment(
      'FIREBASE_PROD_STORAGE_BUCKET',
    );
    const prodBundleId = String.fromEnvironment('FIREBASE_PROD_IOS_BUNDLE_ID');
    final mode = CloudMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => CloudMode.auto,
    );
    final firebaseEnvironment = switch (firebaseEnv) {
      'dev' => FirebaseEnvironment.dev,
      'prod' => FirebaseEnvironment.prod,
      _ => FirebaseEnvironment.invalid,
    };
    final productionOptions =
        firebaseEnvironment == FirebaseEnvironment.prod &&
            prodApiKey.isNotEmpty &&
            prodAppId.isNotEmpty &&
            prodSenderId.isNotEmpty &&
            prodProjectId.isNotEmpty
        ? FirebaseOptions(
            apiKey: prodApiKey,
            appId: prodAppId,
            messagingSenderId: prodSenderId,
            projectId: prodProjectId,
            storageBucket: prodStorageBucket.isEmpty ? null : prodStorageBucket,
            iosBundleId: prodBundleId.isEmpty ? null : prodBundleId,
          )
        : null;
    return CloudConfig(
      mode: mode,
      firebaseEnvironment: firebaseEnvironment,
      // The Android emulator reaches the host machine via 10.0.2.2.
      emulatorHost: host.isNotEmpty
          ? host
          : (defaultTargetPlatform == TargetPlatform.android
                ? '10.0.2.2'
                : 'localhost'),
      releaseBuild: kReleaseMode,
      productionOptions: productionOptions,
      appCheckDebugToken: debugToken.isEmpty ? null : debugToken,
    );
  }

  final CloudMode mode;
  final String emulatorHost;
  final bool releaseBuild;
  final FirebaseEnvironment firebaseEnvironment;

  /// Release builds may connect only with explicit, build-time PROD options.
  final FirebaseOptions? productionOptions;

  bool get productionRequested =>
      firebaseEnvironment == FirebaseEnvironment.prod;

  bool get environmentValid =>
      firebaseEnvironment != FirebaseEnvironment.invalid;

  bool get releaseCloudAllowed => !releaseBuild || productionOptions != null;

  /// Optional App Check debug token registered in the console, passed at
  /// build time (`--dart-define=APP_CHECK_DEBUG_TOKEN=...`) so it survives
  /// reinstalls. Never committed; ignored in release builds.
  final String? appCheckDebugToken;

  /// Local-only project for the Emulator Suite. The `demo-` prefix tells
  /// Firebase tools it is not a real project: these are NOT credentials and
  /// can't reach any Google server.
  static const demoProjectId = 'demo-ball-sort-party';

  /// The native iOS SDK validates option formats: the app id hash must match
  /// the bundle id (so iOS reuses the registered, public iOS app id) and the
  /// API key must look like a real one (a well-formed placeholder that grants
  /// nothing). The `demo-` project id keeps every request on the emulators.
  static FirebaseOptions get demoOptions => FirebaseOptions(
    apiKey: 'AIzaSyDemoLocalEmulatorOnly000000000000',
    appId: defaultTargetPlatform == TargetPlatform.iOS
        ? DefaultFirebaseOptions.ios.appId
        : '1:000000000000:android:0000000000000000',
    messagingSenderId: '000000000000',
    projectId: demoProjectId,
  );

  /// Local Emulator Suite ports (must match firebase.json).
  static const authPort = 9099;
  static const firestorePort = 8080;
  static const functionsPort = 5001;

  /// App Check providers, kept strictly separate:
  /// - debug builds and the emulator → debug providers (register the debug
  ///   token printed in the device log under App Check → Manage debug tokens);
  /// - release builds → Play Integrity (Android) and App Attest with
  ///   DeviceCheck fallback (iOS).
  AppCheckPlan get appCheck => (releaseBuild && mode != CloudMode.emulator)
      ? const AppCheckPlan(
          android: AndroidPlayIntegrityProvider(),
          apple: AppleAppAttestWithDeviceCheckFallbackProvider(),
          isDebug: false,
        )
      : AppCheckPlan(
          android: AndroidDebugProvider(debugToken: appCheckDebugToken),
          apple: AppleDebugProvider(debugToken: appCheckDebugToken),
          isDebug: true,
        );
}

class AppCheckPlan {
  const AppCheckPlan({
    required this.android,
    required this.apple,
    required this.isDebug,
  });

  final AndroidAppCheckProvider android;
  final AppleAppCheckProvider apple;
  final bool isDebug;
}
