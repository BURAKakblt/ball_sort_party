import 'dart:math';

import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/engine/solver.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/levels/level_variant.dart';
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/game/session/level_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('every published level gets only solver-checked variants', () {
    LevelVariantFactory.resetForTests();
    final solver = const Solver();
    for (final level in kLevels) {
      final variant = LevelVariantFactory.forNewAttempt(
        level,
        random: Random(1000 + level.number),
      );
      final state = variant.createState();
      expect(state.isSolved, isFalse, reason: 'level ${level.number}');
      expect(solver.isSolvable(state), isTrue, reason: 'level ${level.number}');
      expect(variant.par, level.par);
      expect(variant.starsFor(variant.par), 3);
      expect(
        state.bottles.map((b) => b.length).toList(),
        level.createState().bottles.map((b) => b.length).toList(),
        reason: 'level ${level.number} keeps fill levels',
      );
    }
  });

  test('the extension keeps its exact puzzle and move target on retries', () {
    for (final level in kLevels.skip(50)) {
      expect(LevelVariantFactory.forNewAttempt(level), same(level));
    }
  });

  test('ten new entries avoid repeating the same combination', () {
    LevelVariantFactory.resetForTests();
    final level = kLevels[9];
    final layouts = <String>{};
    for (var i = 0; i < 10; i++) {
      final variant = LevelVariantFactory.forNewAttempt(
        level,
        random: Random(2000 + i),
      );
      layouts.add(variant.layout.join('|'));
    }
    expect(layouts.length, greaterThanOrEqualTo(2));
    final ordered = [
      for (var i = 0; i < 10; i++)
        LevelVariantFactory.forNewAttempt(
          level,
          random: Random(3000 + i),
        ).layout.join('|'),
    ];
    for (var i = 1; i < ordered.length; i++) {
      expect(ordered[i], isNot(ordered[i - 1]), reason: 'entry $i repeats');
    }
  });

  test(
    'a randomized attempt survives an app restart with its start board',
    () async {
      SharedPreferences.setMockInitialValues({});
      final p = await PlayerProgress.load();
      final variant = LevelVariantFactory.forNewAttempt(
        kLevels[9],
        random: Random(42),
      );
      final session = LevelSession(variant, p);
      final move = session.engine.state.validMoves().first;
      session.engine.move(move.from, move.to);
      session.save();

      final reopened = await PlayerProgress.load();
      final restored = LevelSession(kLevels[9], reopened);
      expect(restored.engine.initialState.toLayout(), variant.layout);
      expect(restored.engine.state.toLayout(), session.engine.state.toLayout());
    },
  );

  test('abandoning a run clears only temporary board state', () async {
    SharedPreferences.setMockInitialValues({});
    final p = await PlayerProgress.load();
    p.completeLevel(1, 3);
    final session = LevelSession(kLevels.first, p);
    final move = session.engine.state.validMoves().first;
    session.engine.move(move.from, move.to);
    session.save();
    final coins = p.coins;
    expect(p.abandonRun(1), isTrue);
    expect(p.runFor(1), isNull);
    expect(p.coins, coins);
    expect(p.isCleared(1), isTrue);
  });

  test(
    'abandoning FAILED clears rescue state without charging again',
    () async {
      SharedPreferences.setMockInitialValues({});
      final p = await PlayerProgress.load();
      final session = LevelSession(kLevels.first, p);
      final move = session.engine.state.validMoves().first;
      session.engine.move(move.from, move.to);
      session.fail(BoardStatus.deadlock);
      expect(p.lives, PlayerProgress.maxLives - 1);
      expect(p.abandonRun(1), isTrue);

      final fresh = LevelSession(kLevels.first, p);
      expect(fresh.isFailed, isFalse);
      expect(fresh.engine.moveCount, 0);
      expect(p.lives, PlayerProgress.maxLives - 1);
    },
  );
}
