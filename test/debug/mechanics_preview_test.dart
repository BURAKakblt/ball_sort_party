import 'dart:io';

import 'package:ball_sort_party/audio/audio_service.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/debug/mechanics_preview.dart';
import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/engine/solver.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('demo boards', () {
    for (final b in previewBoards) {
      test('"${b.title}" is valid, solvable and its script shows the mechanic', () {
        expect(b.level.mechanics.validate(b.level.layout), isEmpty);
        expect(const Solver().analyze(b.level.createState()), Solvability.solvable);
        final e = GameEngine(b.level.createState());
        final before = e.state;
        for (final (from, to) in b.script) {
          expect(e.move(from, to), isNotNull, reason: '$from → $to');
        }
        final after = e.state;
        if (before.hidden.isNotEmpty) expect(after.hidden.length, lessThan(before.hidden.length));
        for (final entry in before.modifiers.entries) {
          if (entry.value is LockModifier && b.title == 'Kilitli şişe') {
            expect(after.isBlocked(entry.key), isFalse, reason: 'the lock opens');
          }
          if (entry.value is IceModifier && (b.title == 'Buzlu şişe' || b.title == 'Üçü bir arada')) {
            expect(after.isBlocked(entry.key), isFalse, reason: 'the ice breaks');
          }
        }
      });
    }
  });

  testWidgets('every preview page builds and plays without errors', (tester) async {
    tester.view.physicalSize = const Size(430, 932) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final progress = PlayerProgress.withStore(MemoryProgressStore());
    await tester.pumpWidget(MechanicsPreviewApp(progress: progress, audio: AudioService.disabled()));
    await tester.pump(const Duration(milliseconds: 300));
    for (final page in ['Tahtalar', 'Sesler', 'Kartlar', 'Toplar']) {
      // The page bar scrolls sideways on narrow screens.
      await tester.ensureVisible(find.text(page));
      await tester.pump();
      await tester.tap(find.text(page));
      await tester.pump(const Duration(milliseconds: 300));
      if (page == 'Tahtalar') {
        for (final b in previewBoards) {
          await tester.ensureVisible(find.text(b.title));
          await tester.tap(find.text(b.title));
          await tester.pump(const Duration(milliseconds: 200));
          await tester.tap(find.text('OTOMATİK'));
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.tap(find.text('GERİ AL'));
          await tester.pump(const Duration(milliseconds: 800));
        }
      }
      if (page == 'Kartlar') {
        await tester.tap(find.text('BUZLARI KIR!'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Geçerli hamleler yaparak buzlu şişeyi çöz.'), findsOneWidget);
        await tester.tap(find.text('ANLADIM'));
        await tester.pump(const Duration(milliseconds: 500));
      }
    }
    expect(tester.takeException(), isNull);
    // The preview never writes a real save: its store is in memory only.
    expect(progress.coins, PlayerProgress.startingCoins);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (name, size) in const [
    ('iPhone SE', Size(375, 667)),
    ('iPhone 17 Pro Max landscape', Size(956, 440)),
    ('iPad 13 landscape', Size(1376, 1032)),
  ]) {
    testWidgets('$name: board, note and controls never overlap', (tester) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final progress = PlayerProgress.withStore(MemoryProgressStore());
      await tester.pumpWidget(
        MechanicsPreviewApp(progress: progress, audio: AudioService.disabled(), initialPage: 1, initialBoard: 4),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      final board = tester.getRect(find.byType(GameWidget<BallSortGame>));
      final game = tester.widget<GameWidget<BallSortGame>>(find.byType(GameWidget<BallSortGame>)).game!;
      // Everything drawn on the board stays inside its box…
      for (var i = 0; i < game.engine.state.bottleCount; i++) {
        final r = game.bottleRect(i).shift(board.topLeft);
        expect(board.inflate(0.5).contains(r.topLeft) && board.inflate(0.5).contains(r.bottomRight), isTrue,
            reason: 'bottle $i $r outside board $board');
      }
      // …and no control or text sits on the box.
      for (final label in ['YENİDEN', 'OTOMATİK', 'GERİ AL', '+ŞİŞE', 'Az hareket', previewBoards[4].note]) {
        final r = tester.getRect(find.text(label));
        expect(r.overlaps(board.deflate(0.5)), isFalse, reason: '"$label" $r overlaps board $board');
      }
      expect(game.ballDiameter, greaterThanOrEqualTo(22));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  test('the app entry point never reaches the preview', () {
    final reachable = <String>{};
    void walk(String path) {
      if (!reachable.add(path)) return;
      final src = File(path).readAsStringSync();
      for (final m in RegExp(r"^import '([^':]+\.dart)';", multiLine: true).allMatches(src)) {
        walk(File(path).parent.uri.resolve(m[1]!).toFilePath());
      }
    }

    walk('${Directory.current.path}/lib/main.dart');
    expect(reachable.where((p) => p.contains('/debug/mechanics_preview.dart') || p.endsWith('main_preview.dart')), isEmpty);
    expect(File('lib/main_preview.dart').readAsStringSync(), contains('if (kReleaseMode)'));
  });
}
