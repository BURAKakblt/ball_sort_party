// DEVELOPER ONLY entry point: the 1.1 balls and mechanics preview.
//
//   flutter run -t lib/main_preview.dart            (simulator or device)
//   flutter run -t lib/main_preview.dart -d macos   (if desktop is enabled)
//
// Not part of the app: lib/main.dart never imports it, so a release build
// of the app contains none of this. Even when built on its own in release
// mode it refuses to start. It uses an in-memory save and never starts
// Firebase, ads or the cloud sync.
import 'dart:io';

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
  // Optional start state, read in this order:
  //  1. a one-shot file preview_launch.txt in the app's temp folder (iOS
  //     simulator, no rebuild: Dart sees no environment on iOS), lines like
  //     PREVIEW_PAGE=1, removed after reading;
  //  2. environment variables (desktop);
  //  3. --dart-define=NAME=value.
  // PREVIEW_PAGE=1 PREVIEW_BOARD=3 opens a board, PREVIEW_AUTOPLAY=true plays
  // its demo, PREVIEW_STEPS=2 stops after two moves.
  final launch = _readLaunchFile();
  String? value(String name) => launch[name] ?? Platform.environment[name];
  int setting(String name, int fromDefine) => int.tryParse(value(name) ?? '') ?? fromDefine;
  final autoplay = value('PREVIEW_AUTOPLAY') ?? (const bool.fromEnvironment('PREVIEW_AUTOPLAY') ? 'true' : '');
  runApp(MechanicsPreviewApp(
    progress: progress,
    audio: audio,
    initialPage: setting('PREVIEW_PAGE', const int.fromEnvironment('PREVIEW_PAGE')),
    initialBoard: setting('PREVIEW_BOARD', const int.fromEnvironment('PREVIEW_BOARD')),
    autoplay: autoplay == 'true',
    autoplaySteps: setting('PREVIEW_STEPS', const int.fromEnvironment('PREVIEW_STEPS', defaultValue: -1)),
  ));
}

Map<String, String> _readLaunchFile() {
  try {
    final file = File('${Directory.systemTemp.path}/preview_launch.txt');
    if (!file.existsSync()) return const {};
    final lines = file.readAsLinesSync();
    file.deleteSync();
    return {
      for (final line in lines)
        if (line.contains('=')) line.substring(0, line.indexOf('=')).trim(): line.substring(line.indexOf('=') + 1).trim(),
    };
  } on FileSystemException {
    return const {};
  }
}
