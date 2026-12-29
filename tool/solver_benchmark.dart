// ignore_for_file: avoid_print
// Solver timing over the published levels and the synthetic mechanics
// levels: the in-game check (DFS, BoardAnalyzer budget) and the offline BFS
// par. Usage: dart run tool/solver_benchmark.dart
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/game/engine/game_state.dart';
import 'package:ball_sort_party/game/engine/solver.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';

import 'mechanics_vectors.dart';

void main() {
  void run(String name, List<GameState> boards, {bool bfs = true}) {
    const dfs = Solver(maxStates: BoardAnalyzer.budget);
    const offline = Solver(maxStates: 3000000);
    final t = Stopwatch()..start();
    var unknown = 0;
    final per = <int>[];
    for (final b in boards) {
      final s = Stopwatch()..start();
      if (dfs.analyze(b) == Solvability.unknown) unknown++;
      per.add(s.elapsedMicroseconds);
    }
    final dfsMs = t.elapsedMilliseconds;
    per.sort();
    t.reset();
    if (bfs) {
      for (final b in boards) {
        offline.minimumMoves(b);
      }
    }
    print('$name: ${boards.length} boards  check total ${dfsMs}ms  '
        'median ${(per[per.length ~/ 2] / 1000).toStringAsFixed(2)}ms  '
        'max ${(per.last / 1000).toStringAsFixed(1)}ms  unknown $unknown'
        '${bfs ? '  BFS par total ${t.elapsedMilliseconds}ms' : ''}');
  }

  run('levels 1-50', [for (final l in kLevels.take(50)) l.createState()]);
  run('levels 51-200', [for (final l in kLevels.skip(50)) l.createState()], bfs: false);
  run('mechanics 9001-9007', [for (final l in mechanicsLevels) l.createState()]);
}
