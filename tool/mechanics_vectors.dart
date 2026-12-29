// Shared Dart ↔ TypeScript test vectors for the mechanics (mystery, lock,
// ice). Written to functions/test/mechanics_vectors.json by
// tool/export_levels.dart; test/engine/mechanics_parity_test.dart checks the
// file is current and functions/test/economy.test.ts checks verify.ts reaches
// exactly the same result for every case.
//
// The levels are synthetic (numbers 9001+); they never ship.
import 'dart:convert';
import 'dart:math';

import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/engine/game_state.dart';
import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/engine/solution_proof.dart';
import 'package:ball_sort_party/game/engine/solver.dart';
import 'package:ball_sort_party/game/levels/level.dart';

const _lockS = LockModifier(BallType.baseball);
const _lockB = LockModifier(BallType.basketball);

/// Synthetic levels covering each mechanic alone and combined.
final List<Level> mechanicsLevels = [
  const Level(
    number: 9001, // lock (empty locked bottle)
    par: 0,
    layout: ['FBFB', 'BFBF', '', 'SS', 'SS'],
    mechanics: LevelMechanics(modifiers: {2: _lockS}),
  ),
  const Level(
    number: 9002, // ice: two independent counters, one frozen bottle holds a ball
    par: 0,
    layout: ['FBF', 'BFBF', '', 'B', 'SS', 'SS', ''],
    mechanics: LevelMechanics(modifiers: {2: IceModifier(3), 3: IceModifier(6)}),
  ),
  const Level(
    number: 9003, // mystery
    par: 0,
    layout: ['BFBS', 'FSFB', 'SBSF', '', ''],
    mechanics: LevelMechanics(hidden: [(0, 0), (0, 1), (1, 0), (2, 1)]),
  ),
  const Level(
    number: 9004, // lock + mystery
    par: 0,
    layout: ['FBFB', 'BFSF', 'SBS', 'S', '', ''],
    mechanics: LevelMechanics(hidden: [(0, 1), (1, 1), (2, 0)], modifiers: {4: _lockS}),
  ),
  const Level(
    number: 9005, // ice + mystery
    par: 0,
    layout: ['FBFB', 'BFBF', 'SS', 'SS', ''],
    mechanics: LevelMechanics(hidden: [(0, 0), (1, 2)], modifiers: {4: IceModifier(4)}),
  ),
  const Level(
    number: 9006, // lock (holding a ball) + ice on different bottles
    par: 0,
    layout: ['FBF', 'BFBF', 'SSB', '', 'S', 'S', ''],
    mechanics: LevelMechanics(modifiers: {3: IceModifier(2), 5: _lockB}),
  ),
  const Level(
    number: 9007, // all three
    par: 0,
    layout: ['FBFB', 'BFTF', 'TSTB', 'SS', '', 'ST', '', ''],
    mechanics: LevelMechanics(
      hidden: [(0, 0), (1, 1), (2, 1)],
      modifiers: {4: IceModifier(3), 6: LockModifier(BallType.tennis)},
    ),
  ),
];

Map<String, Object?> _end(GameState? s) => s == null
    ? {'ok': false}
    : {
        'ok': true,
        'board': s.toLayout(),
        'transfers': s.transfers,
        'hidden': ([for (final (b, k) in s.hidden) '$b.$k']..sort()),
        'solved': s.isSolved,
      };

/// A random but legal session: moves, undos, a shuffle and maybe the extra
/// bottle, recorded by the engine exactly as the game records it.
String _randomSession(Level level, Random rnd) {
  final e = GameEngine(level.createState());
  for (var step = 0; step < 40 && !e.isSolved; step++) {
    final roll = rnd.nextInt(20);
    if (roll == 0 && e.canAddBottle) {
      e.addExtraBottle();
    } else if (roll == 1) {
      e.shuffle(rnd, attempts: 10);
    } else if (roll <= 4 && e.canUndo) {
      e.undo();
    } else {
      final moves = e.state.validMoves().toList();
      if (moves.isEmpty) break;
      final m = moves[rnd.nextInt(moves.length)];
      e.move(m.from, m.to);
    }
  }
  final proof = e.proof!;
  final end = SolutionProof.replayFrom(level.createState(), proof)!;
  // The record must lead exactly to the engine's board and ice progress.
  if (end.toLayout().join('|') != e.state.toLayout().join('|') || end.transfers != e.state.transfers) {
    throw StateError('record diverged from the engine on level ${level.number}: $proof');
  }
  return proof;
}

String mechanicsVectorsJson() {
  const solver = Solver(maxStates: 400000);
  final cases = <Map<String, Object?>>[];
  void add(Level level, String name, String proof) => cases.add({
    'level': level.number,
    'name': name,
    'proof': proof,
    'expect': _end(SolutionProof.replay(level, proof)),
  });

  for (final level in mechanicsLevels) {
    final errors = level.mechanics.validate(level.layout);
    if (errors.isNotEmpty) throw StateError('level ${level.number}: $errors');
    final solution = solver.solve(level.createState());
    if (solution == null) throw StateError('level ${level.number} is not solvable');
    add(level, 'solver solution', solution.map((m) => SolutionProof.move(m.from, m.to)).join());
    final rnd = Random(level.number);
    for (var i = 0; i < 12; i++) {
      add(level, 'random session $i', _randomSession(level, rnd));
    }
  }

  Level lv(int n) => mechanicsLevels.firstWhere((l) => l.number == n);
  // Hand-made cases with the verdict they MUST get (checked here, so the
  // fixture can't silently encode a wrong expectation).
  void expectCase(int n, String name, String proof, {required bool ok}) {
    final end = SolutionProof.replay(lv(n), proof);
    if ((end != null) != ok) throw StateError('$n "$name": expected ok=$ok');
    add(lv(n), name, proof);
  }

  expectCase(9001, 'move into a locked bottle', '02', ok: false);
  expectCase(9001, 'lock still closed with an incomplete key', '3402', ok: false);
  expectCase(9001, 'lock opens once the key bottle is complete', '343402', ok: true);
  expectCase(9002, 'move into ice before it thaws', '02', ok: false);
  expectCase(9002, 'ice thaws after exactly 3 transfers', '45544502', ok: true);
  expectCase(9002, 'ice is still frozen after 2 transfers', '455402', ok: false);
  expectCase(9002, 'the second ice is still frozen at 3 transfers', '45544503', ok: false);
  expectCase(9002, 'a frozen bottle cannot give its ball', '36', ok: false);
  expectCase(9002, 'shuffle may not change a frozen bottle', '~BBF.BFBF..F.SS.SS.;', ok: false);
  expectCase(9002, 'shuffle around frozen bottles is fine', '~BFF.FBBF..B.SS.SS.;', ok: true);
  expectCase(9003, 'shuffle may not move a mystery ball', '~FFBS.BSFB.SBSF..;', ok: false);
  expectCase(9003, 'shuffle keeping mystery balls in place is fine', '~BFSB.FBSF.FBSS..;', ok: true);
  expectCase(9005, 'shuffle may not reveal a mystery ball by completing its bottle', '~FFFS.BBBB.FS.SS.;', ok: false);
  expectCase(9004, 'locked bottle refuses balls', '34', ok: false);
  expectCase(9006, 'locked bottle holding a ball cannot give it', '54', ok: false);
  expectCase(9006, 'frozen bottle refuses a ball', '03', ok: false);
  expectCase(9007, 'an extra bottle does not thaw ice', '+04', ok: false);
  expectCase(9007, 'the extra bottle is a plain bottle', '+07', ok: true);
  return const JsonEncoder.withIndent('  ').convert({
    '_comment': 'GENERATED by tool/export_levels.dart (tool/mechanics_vectors.dart). Do not edit.',
    'levels': [
      for (final l in mechanicsLevels)
        {'number': l.number, 'capacity': l.capacity, 'par': l.par, 'layout': l.layout, 'mechanics': l.mechanics.encode()},
    ],
    'cases': cases,
  });
}
