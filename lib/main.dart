import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'build_identity.dart';
import 'audio/audio_service.dart';
import 'audio/audioplayers_backend.dart';
import 'cloud/cloud_bootstrap.dart';
import 'cloud/cloud_config.dart';
import 'cloud/sync_outbox.dart';
import 'cloud/sync_service.dart';
import 'data/player_progress.dart';
import 'data/progress_store.dart';
import 'economy/economy_service.dart';
import 'services/ad_config.dart';
import 'services/ad_consent_service.dart';
import 'services/rewarded_ad_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  BuildIdentity.trace();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ),
  );
  final progress = await PlayerProgress.load();
  final audio = AudioService(AudioplayersBackend(), progress);
  // Audio failures are logged and never block startup.
  await audio.init();
  final sync = SyncService(
    progress: progress,
    outbox: SyncOutbox(
      SharedPreferencesStore(await SharedPreferences.getInstance()),
    ),
  );
  final economy = EconomyService(progress: progress);
  final consent = AdConsentService();
  final ads = GoogleRewardedAdService(
    runtime: AdsRuntime(AdConfig.fromEnvironment(), consent),
    economy: economy,
  );
  runApp(
    BallSortPartyApp(
      progress: progress,
      audio: audio,
      sync: sync,
      economy: economy,
      ads: ads,
      adConsent: consent,
    ),
  );
  // Loading is non-blocking. Offline/unconfigured builds leave ad controls
  // disabled and never interrupt game play.
  unawaited(ads.start());
  // Offline-first: the game is already running; the cloud connects in the
  // background (or reports "not configured") and never blocks play.
  // Firebase is used only for progress/stars in this release. The optional
  // Cloud Functions economy backend remains in the source for later, but is
  // not attached to the production app.
  unawaited(startCloud(sync, CloudConfig.fromEnvironment()));
}
