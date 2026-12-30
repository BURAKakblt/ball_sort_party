// DEVELOPER ONLY entry point: the 1.1 balls and mechanics preview.
//
//   flutter run -t lib/main_preview.dart            (simulator or device)
//   flutter run -t lib/main_preview.dart -d macos   (if desktop is enabled)
//
// Not part of the app: lib/main.dart never imports it, so a release build
// of the app contains none of this. Even when built on its own in release
// mode it refuses to start. It uses an in-memory save and never starts
// Firebase, ads or the cloud sync.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'audio/audio_service.dart';
import 'audio/audioplayers_backend.dart';
import 'data/player_progress.dart';
import 'debug/mechanics_preview.dart';

Future<void> main() async {
  if (kReleaseMode) {
    runApp(const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('Ön izleme yalnızca debug/profile derlemesinde çalışır.')),
    ));
    return;
  }
  WidgetsFlutterBinding.ensureInitialized();
  final progress = PlayerProgress.withStore(MemoryProgressStore());
  final audio = AudioService(AudioplayersBackend(), progress);
  await audio.init();
  // Optional: --dart-define=PREVIEW_PAGE=1 --dart-define=PREVIEW_BOARD=4
  // --dart-define=PREVIEW_AUTOPLAY=true opens a board and plays its demo.
  runApp(MechanicsPreviewApp(
    progress: progress,
    audio: audio,
    initialPage: const int.fromEnvironment('PREVIEW_PAGE'),
    initialBoard: const int.fromEnvironment('PREVIEW_BOARD'),
    autoplay: const bool.fromEnvironment('PREVIEW_AUTOPLAY'),
  ));
}
