import 'level.dart';
import 'level_catalog.dart';
import 'packs/pack_0001_0050.dart';
import 'packs/pack_0051_0100.dart';
import 'packs/pack_0101_0150.dart';
import 'packs/pack_0151_0200.dart';

export 'level_catalog.dart' show LevelBand, LevelCatalog, LevelPack, LevelRhythm;

/// Published level packs, in order. Level numbers are permanent ids:
/// new content is APPENDED as a new pack (201–250, 251–300, …) and the
/// generated server/rules copies are refreshed with
/// `dart run tool/export_levels.dart`. Never renumber or reorder.
///
/// Every level is PROVEN solvable (search finished below its state limit)
/// and `par` is the BFS optimum; no two levels are the same puzzle (also
/// after renaming the sports), at least 25 % of ball positions differ and no
/// two share 2+ bottles (`test/engine/levels_test.dart`).
const List<LevelPack> kLevelPacks = [
  LevelPack(
    id: '0001-0050',
    bands: [LevelBand.tutorial, LevelBand.easy, LevelBand.medium, LevelBand.mediumHard, LevelBand.hard],
    levels: kLevels1to50,
  ),
  LevelPack(id: '0051-0100', bands: [LevelBand.expert], levels: kLevels51to100),
  LevelPack(id: '0101-0150', bands: [LevelBand.master], levels: kLevels101to150),
  LevelPack(id: '0151-0200', bands: [LevelBand.legend], levels: kLevels151to200),
];

/// All levels of the active catalog (see [LevelCatalog]).
List<Level> get kLevels => LevelCatalog.instance.levels;
