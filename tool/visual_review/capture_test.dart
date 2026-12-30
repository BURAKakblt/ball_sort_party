// Renders the developer preview (real widgets, engine and Flame board) at the
// supported screen sizes and writes PNGs to artifacts/visual-review/.
// Not part of the test suite (lives in tool/). Run on demand:
//
//   flutter test tool/visual_review/capture_test.dart
//
// Text uses Roboto from the Flutter SDK cache (tests have no system font);
// on devices the app uses the platform font.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/audio/audio_service.dart';
import 'package:ball_sort_party/core/theme/app_theme.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/debug/mechanics_preview.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/screens/game/game_screen.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/widgets/board_fit_test.dart' show mechanicsLevel;

const devices = {
  'iphone_se': Size(375, 667),
  'iphone_13': Size(390, 844),
  'iphone_17_pro_max': Size(440, 956),
  'ipad_11': Size(834, 1194),
  'ipad_13': Size(1032, 1376),
  'iphone_17_pro_max_landscape': Size(956, 440),
  'ipad_13_landscape': Size(1376, 1032),
};

Future<void> _loadFonts() async {
  // FLUTTER_ROOT is set by `flutter test`.
  final sdk = Platform.environment['FLUTTER_ROOT']!;
  final fonts = '$sdk/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final bytes = File('$fonts/$f').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  final out = Directory('artifacts/visual-review')..createSync(recursive: true);
  final theme = AppTheme.dark.copyWith(
    textTheme: AppTheme.dark.textTheme.apply(fontFamily: 'Roboto'),
    primaryTextTheme: AppTheme.dark.primaryTextTheme.apply(fontFamily: 'Roboto'),
  );

  Future<void> shot(
    WidgetTester tester,
    String name,
    Size size,
    Widget app, {
    int frames = 12,
    Future<void> Function(WidgetTester t)? before,
  }) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepaintBoundary(key: const ValueKey('shot'), child: DefaultTextStyle(
      style: const TextStyle(fontFamily: 'Roboto'),
      child: app,
    )));
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (before != null) await before(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
    final bytes = await tester.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 2);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    File('${out.path}/$name.png').writeAsBytesSync(bytes!);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  MechanicsPreviewApp app({int page = 0, int board = 0, bool autoplay = false}) => MechanicsPreviewApp(
    progress: PlayerProgress.withStore(MemoryProgressStore()),
    audio: AudioService.disabled(),
    initialPage: page,
    initialBoard: board,
    autoplay: autoplay,
    theme: theme,
  );

  for (final e in devices.entries) {
    testWidgets('${e.key}: balls', (t) => shot(t, '${e.key}__01_balls', e.value, app()));
    testWidgets('${e.key}: all mechanics board', (t) => shot(t, '${e.key}__02_all_mechanics', e.value, app(page: 1, board: 4)));
  }
  // Each mechanic on the largest phone, mid-way through its demo.
  for (var b = 0; b < previewBoards.length; b++) {
    testWidgets('board $b start', (t) => shot(t, 'iphone_17_pro_max__board${b}_a_start', devices['iphone_17_pro_max']!, app(page: 1, board: b)));
    testWidgets('board $b played', (t) => shot(t, 'iphone_17_pro_max__board${b}_b_played', devices['iphone_17_pro_max']!, app(page: 1, board: b, autoplay: true), frames: 45));
  }
  testWidgets('tutorial cards page', (t) => shot(t, 'iphone_13__03_cards_page', devices['iphone_13']!, app(page: 3)));

  // The real game screen: 9 bottles with all mechanics plus the extra bottle.
  for (final name in ['iphone_se', 'iphone_13', 'ipad_11', 'ipad_13']) {
    testWidgets('$name: game screen, 10 bottles', (t) async {
      // Level 2: level 1 shows the first-game hint above the board.
      final nine = mechanicsLevel(9);
      final level = Level(number: 2, par: nine.par, layout: nine.layout, mechanics: nine.mechanics);
      LevelCatalog.debugOverride(
        LevelCatalog([
          LevelPack(id: 'review', bands: [const LevelBand('Review', 1, 2)], levels: [kLevels.first, level]),
        ]),
      );
      addTearDown(() => LevelCatalog.debugOverride(null));
      // ignore: invalid_use_of_visible_for_testing_member (runs under flutter test)
      SharedPreferences.setMockInitialValues({});
      final p = await PlayerProgress.load();
      for (final kind in ['mystery', 'ice', 'lock']) {
        p.markTutorialSeen(kind);
      }
      await shot(
        t,
        '${name}__04_game_10_bottles',
        devices[name]!,
        AppScope(progress: p, child: MaterialApp(theme: theme, home: GameScreen(level: level))),
        before: (t) async {
          t.widget<GameWidget<BallSortGame>>(find.byType(GameWidget<BallSortGame>)).game!.addExtraBottle();
          for (var i = 0; i < 12; i++) {
            await t.pump(const Duration(milliseconds: 100));
          }
        },
      );
    });
  }
}
