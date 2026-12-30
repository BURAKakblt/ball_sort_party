import 'level.dart';
import 'level_data.dart' show kLevelPacks;

/// A named difficulty range shown as a section on the level-select screen.
///
/// Bands are data: every [LevelPack] lists the bands that cover its levels,
/// so a content update adds bands without touching code.
/// Compared by identity: the shipped bands are canonical `const` instances.
final class LevelBand {
  const LevelBand(this.label, this.first, this.last);

  static const tutorial = LevelBand('Başlangıç', 1, 5);
  static const easy = LevelBand('Kolay', 6, 10);
  static const medium = LevelBand('Orta', 11, 20);
  static const mediumHard = LevelBand('Orta-Zor', 21, 35);
  static const hard = LevelBand('Zor', 36, 50);
  static const expert = LevelBand('Uzman', 51, 100);
  static const master = LevelBand('Usta', 101, 150);
  static const legend = LevelBand('Efsane', 151, 200);

  final String label;
  final int first;
  final int last;

  /// Bands of the active catalog, in level order.
  static List<LevelBand> get values => LevelCatalog.instance.bands;

  static LevelBand of(int level) => values.firstWhere((b) => level <= b.last, orElse: () => values.last);

  int get length => last - first + 1;


  @override
  String toString() => 'LevelBand($label, $first–$last)';
}

/// A block of consecutive levels shipped together (1–50, 51–100, …).
///
/// Level numbers are permanent ids: a pack is only ever appended after the
/// last one, so saves, stars and cloud records of earlier levels never move.
final class LevelPack {
  const LevelPack({required this.id, required this.bands, required this.levels});

  /// Stable name, e.g. `'0001-0050'`.
  final String id;
  final List<LevelBand> bands;
  final List<Level> levels;

  int get first => levels.first.number;
  int get last => levels.last.number;
}

/// Rhythm of the campaign used by tooling and future rewards.
abstract final class LevelRhythm {
  /// The 10th level of every group closes the group.
  static bool isGroupFinale(int level) => level % 10 == 0;

  /// Every 50th level is a milestone.
  static bool isMilestone(int level) => level % 50 == 0;

  /// The 6th level of a group is a short breather after the build-up.
  static bool isBreather(int level) => level % 10 == 6;
}

/// The single source of the published levels and their count.
///
/// Everything that depends on the number of levels (progress, unlocks, the
/// level list, server copies, security rules) reads it from here; there is
/// no hard-coded maximum. Adding content = appending a [LevelPack] to
/// `kLevelPacks` and running `dart run tool/export_levels.dart`.
final class LevelCatalog {
  LevelCatalog(List<LevelPack> packs)
    : packs = List.unmodifiable(packs),
      levels = List.unmodifiable([for (final p in packs) ...p.levels]),
      bands = List.unmodifiable([for (final p in packs) ...p.bands]) {
    _validate();
  }

  final List<LevelPack> packs;
  final List<Level> levels;
  final List<LevelBand> bands;

  int get count => levels.length;

  /// Shown when the player has cleared every published level. The campaign
  /// never ends: the next pack continues from the next level number.
  static const comingSoonMessage = 'Yeni bölümler çok yakında!';

  /// Level ids that exist in this catalog.
  bool contains(int number) => number >= 1 && number <= count;

  /// Level by its 1-based number.
  Level operator [](int number) => levels[number - 1];

  void _validate() {
    if (levels.isEmpty) throw StateError('A catalog needs at least one level');
    for (var i = 0; i < levels.length; i++) {
      if (levels[i].number != i + 1) {
        throw StateError('Level numbers must be 1..n without gaps (index $i is ${levels[i].number})');
      }
    }
    var next = 1;
    for (final b in bands) {
      if (b.first != next || b.last < b.first) {
        throw StateError('Bands must cover every level once: $b');
      }
      next = b.last + 1;
    }
    if (next != count + 1) throw StateError('Bands end at ${next - 1}, levels at $count');
    for (final p in packs) {
      if (p.bands.isEmpty || p.bands.first.first != p.first || p.bands.last.last != p.last) {
        throw StateError('Pack ${p.id} bands must match its levels');
      }
    }
  }

  static final LevelCatalog _published = LevelCatalog(kLevelPacks);
  static LevelCatalog? _override;

  /// The active catalog: the published packs, or a test override.
  static LevelCatalog get instance => _override ?? _published;

  /// TEST ONLY. Replaces the catalog (e.g. a synthetic 1000-level update).
  /// Pass null to restore the published packs.
  static void debugOverride(LevelCatalog? catalog) => _override = catalog;
}
