import 'dart:math';

import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';

/// The published packs followed by synthetic 50-level packs up to [count]
/// levels, simulating future content updates (201–250, …, 951–1000).
///
/// Synthetic levels reuse published layouts (they only need to be playable,
/// not unique), so solver checks stay cheap.
LevelCatalog syntheticCatalog(int count) {
  final published = [for (final p in kLevelPacks) ...p.levels];
  final packs = <LevelPack>[...kLevelPacks];
  for (var first = published.length + 1; first <= count; first += 50) {
    final last = min(first + 49, count);
    packs.add(
      LevelPack(
        id: '${first.toString().padLeft(4, '0')}-${last.toString().padLeft(4, '0')}',
        bands: [LevelBand('Paket $first', first, last)],
        levels: [
          for (var n = first; n <= last; n++)
            Level(
              number: n,
              par: published[(n - 1) % published.length].par,
              layout: published[(n - 1) % published.length].layout,
            ),
        ],
      ),
    );
  }
  return LevelCatalog(packs);
}
