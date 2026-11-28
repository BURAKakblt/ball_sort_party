import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../economy/economy_service.dart';
import '../economy/functions_economy_backend.dart';
import '../firebase_options.dart';
import '../game/levels/level_data.dart';
import 'cloud_config.dart';
import 'firebase_backend.dart';
import 'sync_service.dart';

/// Reads the Firebase options; null while the project isn't connected
/// (lib/firebase_options.dart is still the placeholder).
typedef OptionsReader = FirebaseOptions Function();

/// Starts the cloud layer in the background. NEVER throws and never blocks
/// the game: any problem leaves [sync] in "not configured" and the game
/// keeps working offline.
Future<void> startCloud(
  SyncService sync,
  CloudConfig config, {
  OptionsReader readOptions = _defaultOptions,
  EconomyService? economy,
}) async {
  if (config.mode == CloudMode.off) {
    sync.markNotConfigured('Bulut kayıt bu derlemede kapalı');
    return;
  }
  final FirebaseOptions options;
  if (config.mode == CloudMode.emulator) {
    options = CloudConfig.demoOptions; // local emulators only, no real project
  } else {
    try {
      options = readOptions();
    } on UnsupportedError {
      sync.markNotConfigured('Firebase projesi bağlı değil — ilerleme yalnızca bu cihazda');
      return;
    }
  }
  sync.markConnecting();
  try {
    final FirebaseAuth auth;
    final FirebaseFirestore db;
    final FirebaseFunctions functions;
    if (config.mode != CloudMode.emulator) {
      // On iOS the native SDK may already have created [DEFAULT] from
      // GoogleService-Info.plist; reuse it instead of failing as duplicate.
      final app = Firebase.apps.isNotEmpty ? Firebase.app() : await Firebase.initializeApp(options: options);
      // Emulators don't enforce App Check; real projects always get it.
      final plan = config.appCheck;
      await FirebaseAppCheck.instanceFor(app: app).activate(providerAndroid: plan.android, providerApple: plan.apple);
      auth = FirebaseAuth.instanceFor(app: app);
      db = FirebaseFirestore.instanceFor(app: app);
      functions = FirebaseFunctions.instanceFor(app: app, region: FunctionsEconomyBackend.region);
    } else {
      // A separate named app for the demo project, so the emulator build can
      // never fall back to the real project configured in [DEFAULT].
      final app = await Firebase.initializeApp(name: CloudConfig.demoProjectId, options: options);
      auth = FirebaseAuth.instanceFor(app: app);
      db = FirebaseFirestore.instanceFor(app: app);
      await auth.useAuthEmulator(config.emulatorHost, CloudConfig.authPort);
      db.useFirestoreEmulator(config.emulatorHost, CloudConfig.firestorePort);
      functions = FirebaseFunctions.instanceFor(app: app, region: FunctionsEconomyBackend.region)
        ..useFunctionsEmulator(config.emulatorHost, CloudConfig.functionsPort);
    }
    await sync.attach(auth: FirebaseAuthService(auth), repo: FirestoreCloudRepository(db, levelCount: kLevels.length));
    if (economy != null) {
      // The economy follows the progress sync: after every successful upload
      // it connects (the first switch to the server needs the uploaded
      // progress, which caps the imported balance) and flushes queued ops.
      final backend = FunctionsEconomyBackend(functions);
      void onSync() {
        final user = sync.user;
        if (sync.status == SyncStatus.idle && user != null) {
          unawaited(economy.attach(backend, user.uid, progressSynced: true));
        }
      }

      sync.addListener(onSync);
      onSync();
    }
  } catch (e) {
    debugPrint('Cloud start failed: $e');
    sync.markNotConfigured('Firebase başlatılamadı — ilerleme yalnızca bu cihazda');
  }
}

FirebaseOptions _defaultOptions() => DefaultFirebaseOptions.currentPlatform;
