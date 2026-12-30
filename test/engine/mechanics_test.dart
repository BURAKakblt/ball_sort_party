import 'dart:collection';
import 'dart:math';

import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/engine/game_state.dart';
import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/engine/solution_proof.dart';
import 'package:ball_sort_party/game/engine/solver.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/mechanics_vectors.dart' show mechanicsLevels;

Level lv(int n) => mechanicsLevels.firstWhere((l) => l.number == n);
GameEngine engineFor(int n) => GameEngine(lv(n).createState());
const b = BallType.basketball, f = BallType.football, s = BallType.baseball;

/// Plays a solver solution, undoing and replaying every 3rd move.
GameEngine playSolution(Level level) {
  final e = GameEngine(level.createState());
  final solution = const Solver().solve(level.createState())!;
  for (var i = 0; i < solution.length; i++) {
    expect(e.move(solution[i].from, solution[i].to), isNotNull, reason: 'move $i');
    if (i % 3 == 0 && !e.isSolved) {
      e.undo();
      e.move(solution[i].from, solution[i].to);
    }
  }
  return e;
}

void main() {
  group('mystery balls', () {
    test('hidden balls are known to the engine but not shown', () {
      final e = engineFor(9003);
      expect(e.state.hidden, hasLength(4));
      expect(e.state.visibleTypeAt(0, 0), isNull);
      expect(e.state.bottles[0][0], b); // the engine knows the real type
      expect(e.state.visibleTypeAt(0, 3), s);
    });

    test('a ball is revealed when the balls above it are removed', () {
      final e = engineFor(9003); // bottle 0 = B F B S, hidden slots 0 and 1
      e.move(0, 3);
      expect(e.state.isHidden(0, 1), isTrue); // still covered by B
      e.move(0, 4);
      expect(e.state.isHidden(0, 1), isFalse);
      expect(e.state.visibleTypeAt(0, 1), f);
      expect(e.state.isHidden(0, 0), isTrue);
    });

    test('undo never hides a revealed ball again', () {
      final e = engineFor(9003)
        ..move(0, 3)
        ..move(0, 4);
      expect(e.state.isHidden(0, 1), isFalse);
      e.undo(); // B goes back on top of it
      expect(e.state.bottles[0], [b, f, b]);
      expect(e.state.isHidden(0, 1), isFalse);
      e.undo();
      expect(e.state.isHidden(0, 1), isFalse);
      expect(e.state.hidden, hasLength(3));
    });

    test('the balls of a completed bottle are revealed', () {
      final st = GameState.parse(
        ['BBB', 'B', ''],
        mechanics: const LevelMechanics(hidden: [(0, 0)]),
      );
      expect(st.isHidden(0, 0), isTrue);
      expect(st.apply(const Move(1, 0)).hidden, isEmpty);
    });

    test('a top ball can not start hidden; positions must exist', () {
      expect(const LevelMechanics(hidden: [(0, 3)]).validate(['BFBS', 'FSFB', 'SBSF']), isNotEmpty);
      expect(const LevelMechanics(hidden: [(3, 0)]).validate(['BFBS', 'FSFB', 'SBSF', '']), isNotEmpty);
      expect(const LevelMechanics(hidden: [(0, 0), (0, 0)]).validate(['BFBS', 'FSFB', 'SBSF']), isNotEmpty);
      expect(lv(9003).mechanics.validate(lv(9003).layout), isEmpty);
    });

    test('a shuffle never moves or reveals a mystery ball and the server accepts it', () {
      for (var seed = 0; seed < 60; seed++) {
        final e = engineFor(9003);
        final before = e.state;
        if (!e.shuffle(Random(seed))) continue;
        for (final (bottle, slot) in before.hidden) {
          expect(e.state.bottles[bottle][slot], before.bottles[bottle][slot]);
          expect(e.state.isHidden(bottle, slot), isTrue);
        }
        expect(SolutionProof.replay(lv(9003), e.proof!)?.toLayout(), e.state.toLayout());
      }
    });

    test('a reveal that was undone still pins the ball for the next shuffle (server view)', () {
      for (var seed = 0; seed < 40; seed++) {
        final e = engineFor(9003)
          ..move(0, 3)
          ..move(0, 4)
          ..undo(); // the player saw slot (0,1); the record did not
        expect(e.state.isHidden(0, 1), isFalse);
        if (!e.shuffle(Random(seed))) continue;
        expect(e.state.bottles[0][1], f, reason: 'seed $seed');
        expect(SolutionProof.replay(lv(9003), e.proof!), isNotNull, reason: 'seed $seed');
      }
    });

    test('rules ignore visibility: the solved board needs no reveal', () {
      final e = playSolution(lv(9003));
      expect(e.isSolved, isTrue);
      expect(e.state.hidden, isEmpty);
      expect(SolutionProof.solves(lv(9003), e.proof!), isTrue);
    });
  });

  group('locked bottles', () {
    test('a locked bottle can neither take nor give a ball', () {
      final e = engineFor(9001); // bottle 2 locked until baseballs are complete
      expect(e.state.isBlocked(2), isTrue);
      expect(e.validate(0, 2), InvalidReason.locked);
      final r = e.tap(0);
      expect(r, isA<BallSelected>());
      expect(e.tap(2), isA<MoveRejected>().having((x) => x.reason, 'reason', InvalidReason.locked));
      expect(e.moveCount, 0);
      expect(e.history, isEmpty);
      expect(e.proof, '');

      final held = engineFor(9006); // bottle 5 locked, holds a baseball
      expect(held.tap(5), isA<MoveRejected>().having((x) => x.reason, 'reason', InvalidReason.locked));
      expect(held.selected, isNull);
    });

    test('completing the key type opens the lock; undo closes it again', () {
      final e = engineFor(9001)..move(3, 4);
      expect(e.state.isBlocked(2), isTrue); // SSS is not complete
      e.move(3, 4);
      expect(e.state.hasCompleted(s), isTrue);
      expect(e.state.isBlocked(2), isFalse);
      expect(e.move(0, 2), isNotNull);
      e
        ..undo()
        ..undo();
      expect(e.state.isBlocked(2), isTrue);
    });

    test('invalid lock setups are rejected before play', () {
      const keyInside = LevelMechanics(modifiers: {0: LockModifier(BallType.baseball)});
      expect(keyInside.validate(['SFBF', 'BFBS', 'SSFB', '']).join(), contains('own key'));
      const cycle = LevelMechanics(
        modifiers: {0: LockModifier(BallType.baseball), 1: LockModifier(BallType.football)},
      );
      expect(cycle.validate(['FBF', 'SBS', 'FBFB', 'SS', '', '']).join(), contains('wait on each other'));
      const noKey = LevelMechanics(modifiers: {2: LockModifier(BallType.tennis)});
      expect(noKey.validate(['FBFB', 'BFBF', '']).join(), contains('cannot form'));
      expect(lv(9001).mechanics.validate(lv(9001).layout), isEmpty);
      expect(lv(9006).mechanics.validate(lv(9006).layout), isEmpty);
    });

    test('a shuffle leaves a locked bottle untouched', () {
      for (var seed = 0; seed < 40; seed++) {
        final e = engineFor(9006);
        if (!e.shuffle(Random(seed))) continue;
        expect(e.state.bottles[5], [s]);
        expect(e.state.bottles[3], isEmpty); // frozen
        expect(SolutionProof.replay(lv(9006), e.proof!)?.toLayout(), e.state.toLayout());
      }
    });
  });

  group('ice', () {
    IceModifier ice(GameEngine e, int bottle) => e.state.modifiers[bottle]! as IceModifier;

    test('each ice bottle counts its own successful transfers down', () {
      final e = engineFor(9002); // bottle 2: 3 transfers, bottle 3: 6 transfers
      expect(ice(e, 2).remaining(e.state), 3);
      expect(ice(e, 3).remaining(e.state), 6);
      e.move(4, 5);
      expect(ice(e, 2).remaining(e.state), 2);
      expect(ice(e, 3).remaining(e.state), 5);
    });

    test('invalid moves, selection, cancel, shuffle and extra bottle do not count', () {
      final e = engineFor(9002);
      e
        ..tap(0)
        ..tap(0) // select + cancel
        ..tap(0)
        ..tap(2); // frozen target: rejected
      expect(e.tap(4), isA<MoveRejected>()); // mismatch
      e
        ..clearSelection()
        ..shuffle(Random(1))
        ..addExtraBottle();
      expect(e.state.transfers, 0);
      expect(ice(e, 2).remaining(e.state), 3);
      expect(e.validate(0, 2), InvalidReason.frozen);
    });

    test('the bottle thaws at zero; undo restores the previous count', () {
      final e = engineFor(9002)
        ..move(4, 5)
        ..move(5, 4);
      expect(e.state.isBlocked(2), isTrue);
      e.move(4, 5);
      expect(ice(e, 2).remaining(e.state), 0);
      expect(e.state.isBlocked(2), isFalse);
      expect(e.state.isBlocked(3), isTrue);
      expect(e.move(0, 2), isNotNull);
      e.undo();
      expect(e.state.transfers, 3);
      e.undo();
      expect(ice(e, 2).remaining(e.state), 1);
      expect(e.state.isBlocked(2), isTrue);
    });

    test('a frozen bottle keeps its balls and refuses new ones', () {
      final e = engineFor(9002);
      expect(e.tap(3), isA<MoveRejected>().having((x) => x.reason, 'reason', InvalidReason.frozen));
      expect(e.validate(1, 3), InvalidReason.frozen);
    });

    test('ice and lock on the same bottle are not allowed', () {
      expect(() => LevelMechanics.decode('M2=L:S,2=I:3'), throwsFormatException);
      expect(const LevelMechanics(modifiers: {2: IceModifier(0)}).validate(['FBFB', 'BFBF', '']), isNotEmpty);
      expect(const LevelMechanics(modifiers: {2: IceModifier(31)}).validate(['FBFB', 'BFBF', '']), isNotEmpty);
    });

    test('mechanics specs round-trip', () {
      for (final l in mechanicsLevels) {
        final text = l.mechanics.encode();
        expect(LevelMechanics.decode(text).encode(), text);
      }
      expect(LevelMechanics.none.encode(), '');
    });
  });

  group('combinations', () {
    for (final n in [9004, 9005, 9006, 9007]) {
      test('level $n (${lv(n).mechanics.encode()}) plays to a verified win with undo', () {
        final e = playSolution(lv(n));
        expect(e.isSolved, isTrue);
        expect(e.state.hidden, isEmpty);
        expect(SolutionProof.solves(lv(n), e.proof!), isTrue);
      });
    }

    test('lock + ice: the lock ignores transfers, the ice ignores completions', () {
      final e = engineFor(9006); // ice 3 thaws after 2 transfers; lock 5 needs basketballs
      final first = e.state.validMoves().first;
      e.move(first.from, first.to);
      expect(e.state.isBlocked(3), isTrue);
      final second = e.state.validMoves().firstWhere((m) => m.to != first.from || m.from != first.to);
      e.move(second.from, second.to);
      expect(e.state.isBlocked(3), isFalse);
      expect(e.state.isBlocked(5), isTrue);
    });

    test('all three: an extra bottle is plain and helps without thawing anything', () {
      final e = engineFor(9007);
      expect(e.addExtraBottle(), isTrue);
      final extra = e.state.bottleCount - 1;
      expect(e.state.isBlocked(extra), isFalse);
      expect(e.move(0, extra), isNotNull);
      expect(e.state.isBlocked(4), isTrue); // 1 of 3 transfers
      expect(e.state.isBlocked(6), isTrue);
      expect(SolutionProof.replay(lv(9007), e.proof!)?.toLayout(), e.state.toLayout());
    });
  });

  group('solver', () {
    test('a board that only progresses by burning moves for the ice is solvable', () {
      // Without the thaw the only move (TTT → empty) changes nothing; the old
      // pruning skipped it and would have reported a false dead end.
      final st = GameState.parse(
        ['TTT', '', 'T'],
        mechanics: const LevelMechanics(modifiers: {2: IceModifier(2)}),
      );
      expect(const Solver().analyze(st), Solvability.solvable);
      expect(const Solver().minimumMoves(st), 3);
    });

    test('keys separate lock and ice states but merge them once released', () {
      final a = lv(9002).createState();
      final moved = a.apply(const Move(4, 5)).apply(const Move(5, 4));
      expect(moved.toLayout(), a.toLayout());
      expect(moved.canonicalKey, isNot(a.canonicalKey)); // ice is closer to thawing
      final thawedA = GameState(a.bottles, modifiers: a.modifiers, transfers: 6);
      final thawedB = GameState(a.bottles, modifiers: a.modifiers, transfers: 9);
      expect(thawedA.canonicalKey, thawedB.canonicalKey);
      // A locked bottle is not interchangeable with a plain one.
      final l1 = GameState.parse(['S', '', 'FF'], mechanics: const LevelMechanics(modifiers: {1: LockModifier(BallType.football)}));
      final l2 = GameState.parse(['', 'S', 'FF'], mechanics: const LevelMechanics(modifiers: {1: LockModifier(BallType.football)}));
      expect(l1.canonicalKey, isNot(l2.canonicalKey));
    });

    test('never a false "unsolvable": the pruned solver agrees with an exhaustive search', () {
      final rnd = Random(7);
      var checked = 0, unsolvable = 0;
      for (var i = 0; i < 400; i++) {
        final st = _randomMechanicsBoard(rnd);
        if (st == null) continue;
        checked++;
        final exhaustive = _exhaustiveSolvable(st);
        final pruned = const Solver().analyze(st);
        expect(pruned == Solvability.solvable, exhaustive, reason: '${st.toLayout()} ${st.modifiers}');
        if (!exhaustive) unsolvable++;
      }
      expect(checked, greaterThan(200));
      expect(unsolvable, greaterThan(10)); // the sample really tests dead ends
    });

    test('BFS par equals the exhaustive optimum on mechanics boards', () {
      final rnd = Random(11);
      for (var i = 0, n = 0; i < 300 && n < 60; i++) {
        final st = _randomMechanicsBoard(rnd);
        if (st == null || !_exhaustiveSolvable(st)) continue;
        n++;
        expect(const Solver().minimumMoves(st), _exhaustiveMinimum(st), reason: '${st.toLayout()} ${st.modifiers}');
      }
    });

    test('an exhausted budget is "unknown", never a failure', () async {
      final hard = lv(9007).createState();
      expect(const Solver(maxStates: 3).analyze(hard), Solvability.unknown);
      final analyzer = BoardAnalyzer(check: (_) async => Solvability.unknown);
      expect(await analyzer.evaluate(hard), BoardStatus.playing);
      expect(await FailureMonitor(analyzer).check(hard, 1), isNull);
    });

    test('a frozen board with no legal move at all is a real dead end', () async {
      final st = GameState.parse(
        ['FBFB', 'BFBF', ''],
        mechanics: const LevelMechanics(modifiers: {2: IceModifier(3)}),
      );
      expect(st.hasValidMoves, isFalse);
      expect(await BoardAnalyzer(check: BoardAnalyzer.syncCheck).evaluate(st), BoardStatus.deadlock);
    });
  });
}

/// Small random boards (2–3 types, capacity 3) with random ice/lock bottles.
GameState? _randomMechanicsBoard(Random rnd) {
  const cap = 3;
  final types = [BallType.basketball, BallType.football, BallType.baseball].take(2 + rnd.nextInt(2)).toList();
  final balls = [for (final t in types) ...List.filled(cap, t)]..shuffle(rnd);
  final count = types.length + 1 + rnd.nextInt(2);
  final bottles = List.generate(count, (_) => <BallType>[]);
  for (final ball in balls) {
    final open = [for (var i = 0; i < count; i++) if (bottles[i].length < cap) i];
    bottles[open[rnd.nextInt(open.length)]].add(ball);
  }
  final modifiers = <int, BottleModifier>{};
  final a = rnd.nextInt(count), c = rnd.nextInt(count);
  modifiers[a] = IceModifier(1 + rnd.nextInt(4));
  if (c != a && rnd.nextBool()) modifiers[c] = LockModifier(types[rnd.nextInt(types.length)]);
  final st = GameState(bottles, capacity: cap, modifiers: modifiers);
  final layout = st.toLayout();
  if (st.isSolved) return null;
  if (LevelMechanics(modifiers: modifiers).validate(layout, capacity: cap).isNotEmpty) return null;
  return st;
}

/// Exact state: layout + capped transfers. No pruning at all.
String _exactKey(GameState s) {
  final maxIce = s.modifiers.values.whereType<IceModifier>().fold(0, (m, i) => max(m, i.thawMoves));
  return '${s.toLayout().join('|')}#${min(s.transfers, maxIce)}';
}

bool _exhaustiveSolvable(GameState start) => _exhaustiveMinimum(start) != null;

int? _exhaustiveMinimum(GameState start) {
  if (start.isSolved) return 0;
  final seen = {_exactKey(start)};
  final queue = Queue<(GameState, int)>()..add((start, 0));
  while (queue.isNotEmpty) {
    final (st, d) = queue.removeFirst();
    for (final m in st.validMoves()) {
      final next = st.apply(m);
      if (next.isSolved) return d + 1;
      if (seen.add(_exactKey(next))) queue.add((next, d + 1));
    }
  }
  return null;
}
