import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/session/level_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression tests for the life / FAILED rules (iPhone reports, Dec 2026).
void main() {
  late DateTime now;
  DateTime clock() => now;
  final level1 = kLevels[0];

  Future<PlayerProgress> fresh() async {
    SharedPreferences.setMockInitialValues({});
    return PlayerProgress.load(clock: clock);
  }

  /// Simulates closing and reopening the app (after pending writes landed).
  Future<PlayerProgress> reopen(PlayerProgress p) async {
    await p.flush();
    return PlayerProgress.load(clock: clock);
  }

  LevelSession playOneMove(PlayerProgress p) {
    final s = LevelSession(level1, p);
    final m = s.engine.state.validMoves().first;
    s.engine.move(m.from, m.to);
    s.save();
    return s;
  }

  setUp(() => now = DateTime(2026, 12, 16, 12));

  for (var lives = 1; lives <= PlayerProgress.maxLives; lives++) {
    test(
      'entering with $lives lives is free; FAILED costs exactly one',
      () async {
        final p = await fresh();
        while (p.lives > lives) {
          p.loseLife();
        }
        final s = playOneMove(p);
        expect(p.lives, lives, reason: 'entering and playing cost nothing');
        s.fail(BoardStatus.deadlock);
        expect(p.lives, lives - 1);
        // The same FAILED event processed again (duplicate callbacks, reopen).
        s.fail(BoardStatus.deadlock);
        s.ensureFailedLifeCharged();
        LevelSession(level1, p).ensureFailedLifeCharged();
        expect(p.lives, lives - 1);
        final r = await reopen(p);
        expect(r.lives, lives - 1, reason: 'screen and saved balance agree');
        expect(r.isLevelFailed(1), isTrue);
      },
    );
  }

  test('a failure verdict arriving after the menu exit is ignored', () async {
    final p = await fresh();
    final s = playOneMove(p);
    p.abandonRun(1); // ANA MENÜ pressed; the route is still animating out
    s.fail(BoardStatus.unsolvable); // late analyzer result
    s.save(); // late board callback
    expect(p.lives, PlayerProgress.maxLives, reason: 'no life for a dead run');
    expect(p.runFor(1), isNull, reason: 'the abandoned run must not return');
    final r = await reopen(p);
    expect(r.runFor(1), isNull);
    expect(r.lives, PlayerProgress.maxLives);
  });

  test('every new FAILED is a separate event with its own life', () async {
    final p = await fresh();
    final s = playOneMove(p);
    s.fail(BoardStatus.deadlock);
    expect(s.restart(), RestartResult.restartedPaidLife);
    expect(p.lives, PlayerProgress.maxLives - 1, reason: 'retry is free');
    final s2 = playOneMove(p);
    s2.fail(BoardStatus.deadlock);
    expect(p.lives, PlayerProgress.maxLives - 2);
  });

  test(
    '0 lives: no new attempt; the FAILED run can still be rescued',
    () async {
      final p = await fresh();
      while (p.lives > 1) {
        p.loseLife();
      }
      final s = playOneMove(p);
      s.fail(BoardStatus.deadlock);
      expect(p.lives, 0);
      expect(s.restart(), RestartResult.noLives);
      expect(s.isFailed, isTrue);
      expect(p.canStartLevel(1), isTrue, reason: 'reopen FAILED for a rescue');
      expect(p.canStartLevel(2), isFalse, reason: 'no new attempt at 0 lives');
      p.abandonRun(1); // menu
      expect(p.canStartLevel(1), isFalse);
      expect(p.grantLocalAdReward('extraLife'), isTrue);
      expect(p.canStartLevel(1), isTrue, reason: '+1 life from an ad');
    },
  );

  test('0 lives: a brand-new LevelSession cannot persist a run', () async {
    final p = await fresh();
    while (p.lives > 0) {
      p.loseLife();
    }
    final s = LevelSession(level1, p);
    expect(s.canPlay, isFalse);
    final move = s.engine.state.validMoves().first;
    s.engine.move(move.from, move.to);
    s.save();
    s.fail(BoardStatus.deadlock);
    expect(p.runFor(1), isNull);
    expect(p.lives, 0);
    expect(s.undo(), isFalse);
  });

  test('0 lives: a saved ACTIVE run cannot be reopened as gameplay', () async {
    final p = await fresh();
    final s = playOneMove(p);
    expect(p.runFor(1), isNotNull);
    while (p.lives > 0) {
      p.loseLife();
    }
    expect(p.canStartLevel(1), isFalse);
    expect(LevelSession(level1, p).canPlay, isFalse);
    s.abandon();
    expect(p.runFor(1), isNull);
  });

  test('a rescue ad reward is not a transferable inventory bottle', () async {
    final p = await fresh();
    final before = p.extraBottles;
    expect(p.grantLocalAdReward('rescue'), isTrue);
    expect(p.extraBottles, before);
  });
}
