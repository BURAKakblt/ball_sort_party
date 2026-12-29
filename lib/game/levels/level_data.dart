import 'level.dart';

/// Difficulty bands used by the level-select screen and the level tests.
enum LevelBand {
  tutorial('Başlangıç', 1, 5),
  easy('Kolay', 6, 10),
  medium('Orta', 11, 20),
  mediumHard('Orta-Zor', 21, 35),
  hard('Zor', 36, 50),
  expert('Uzman', 51, 100),
  master('Usta', 101, 150),
  legend('Efsane', 151, 200);

  const LevelBand(this.label, this.first, this.last);

  final String label;
  final int first;
  final int last;

  static LevelBand of(int level) => values.firstWhere((b) => level <= b.last, orElse: () => values.last);
}

/// The 200 levels. Layouts are bottom → top.
/// B = Basketbol, F = Futbol, S = Beyzbol, T = Tenis, V = Voleybol.
///
/// Levels 1–50 use `tool/level_gen.dart`. Levels 51–200 follow ten-level arcs:
/// - every level is PROVEN solvable (search finished below its state limit)
///   and `par` is the BFS optimum;
/// - no two levels are the same puzzle (also after renaming the sports), at
///   least 25 % of ball positions differ and no two share 2+ bottles;
/// - the trailing comment is the win rate of a SIMULATED casual player
///   (`difficulty.dart`): an estimate used for tuning, not real player data.
///   Each new arc has a breather at position six and a longer finale.
///
/// Sports are introduced one at a time: basketball + football (1),
/// baseball (3), tennis (6), volleyball (9).
const List<Level> kLevels = [
  Level(number: 1, par: 3, layout: ['BBBF', 'FFFB', '']), // 100 %
  Level(number: 2, par: 6, layout: ['FFBB', 'FBBF', '', '']), // 100 %
  Level(number: 3, par: 8, layout: ['BBSF', 'SSFF', 'BSFB', '', '']), // 100 %
  Level(number: 4, par: 9, layout: ['BBFS', 'SSBF', 'BFSF', '', '']), // 100 %
  Level(number: 5, par: 9, layout: ['SSFS', 'BSBF', 'BBFF', '', '']), // 100 %
  Level(number: 6, par: 12, layout: ['TTSF', 'FBSF', 'BBTT', 'BSSF', '', '']), // 100 %
  Level(number: 7, par: 12, layout: ['TTBF', 'FTST', 'BBSF', 'BFSS', '', '']), // 93 %
  Level(number: 8, par: 13, layout: ['SSFT', 'FFSB', 'BSBT', 'FTBT', '', '']), // 93 %
  Level(number: 9, par: 17, layout: ['VBFT', 'FSBT', 'VVSF', 'STBS', 'VTFB', '', '']), // 80 %
  Level(number: 10, par: 17, layout: ['VBTV', 'VSTV', 'FFSF', 'TSSF', 'BBTB', '', '']), // 71 %
  Level(number: 11, par: 18, layout: ['VTBB', 'SBFV', 'VFFS', 'TSBS', 'VTTF', '', '']), // 69 %
  Level(number: 12, par: 19, layout: ['SVFT', 'VSBT', 'SBVT', 'VFFB', 'SBTF', '', '']), // 69 %
  Level(number: 13, par: 19, layout: ['VBFT', 'FSTV', 'STTF', 'SBVB', 'FBVS', '', '']), // 64 %
  Level(number: 14, par: 19, layout: ['VSVT', 'BTTB', 'BSTS', 'BVFF', 'FVFS', '', '']), // 66 %
  Level(number: 15, par: 18, layout: ['BVSS', 'TFTF', 'BVVF', 'BBTV', 'SFST', '', '']), // 57 %
  Level(number: 16, par: 19, layout: ['TSTF', 'VFBF', 'TFVB', 'VSST', 'BVBS', '', '']), // 62 %
  Level(number: 17, par: 17, layout: ['FFVB', 'SVTV', 'BSTF', 'BSTF', 'SBTV', '', '']), // 51 %
  Level(number: 18, par: 19, layout: ['VFFB', 'BSTV', 'TSTS', 'VFBT', 'BVSF', '', '']), // 51 %
  Level(number: 19, par: 15, layout: ['FBFS', 'BSBF', 'SBSF', '']), // 47 %
  Level(number: 20, par: 18, layout: ['SFVF', 'VFVT', 'SBBS', 'FTTV', 'SBBT', '', '']), // 49 %
  Level(number: 21, par: 17, layout: ['TFSB', 'BTBS', 'TTFS', 'FBFS', '']), // 48 %
  Level(number: 22, par: 20, layout: ['TBFB', 'BTFT', 'SFSS', 'FSTB', '']), // 46 %
  Level(number: 23, par: 17, layout: ['FTSF', 'BBST', 'SFBF', 'TSTB', '']), // 45 %
  Level(number: 24, par: 20, layout: ['FTTB', 'TSFS', 'BTSF', 'SFBB', '']), // 39 %
  Level(number: 25, par: 19, layout: ['BSBS', 'STBS', 'TFTF', 'FBFT', '']), // 38 %
  Level(number: 26, par: 18, layout: ['TBFF', 'STBB', 'STFS', 'BTSF', '']), // 40 %
  Level(number: 27, par: 18, layout: ['VSSB', 'VFFB', 'TVSS', 'VBBT', 'TFFT', '', '']), // 37 %
  Level(number: 28, par: 18, layout: ['FBTB', 'SFSB', 'TSTS', 'FTFB', '']), // 32 %
  Level(number: 29, par: 18, layout: ['BTFB', 'TFTB', 'SFST', 'FSSB', '']), // 33 %
  Level(number: 30, par: 20, layout: ['BTBS', 'SFBF', 'FBTS', 'TFST', '']), // 28 %
  Level(number: 31, par: 18, layout: ['BSFB', 'FTTF', 'TSBB', 'SFST', '']), // 31 %
  Level(number: 32, par: 20, layout: ['TBBS', 'SFBF', 'BSFT', 'FSTT', '']), // 24 %
  Level(number: 33, par: 21, layout: ['TSBS', 'BTSF', 'SBBT', 'FFTF', '']), // 26 %
  Level(number: 34, par: 19, layout: ['FSBB', 'TFFT', 'SBFS', 'BTST', '']), // 25 %
  Level(number: 35, par: 19, layout: ['TFSB', 'SFTT', 'BSBS', 'FTFB', '']), // 23 %
  Level(number: 36, par: 20, layout: ['VVTS', 'FBFT', 'TFVV', 'BSST', 'SFBB', '']), // 23 %
  Level(number: 37, par: 22, layout: ['SBSF', 'SVVT', 'VFFT', 'BTBT', 'FSVB', '']), // 20 %
  Level(number: 38, par: 19, layout: ['STST', 'STFB', 'BFTF', 'FBBS', '']), // 18 %
  Level(number: 39, par: 20, layout: ['BSBT', 'SBFB', 'FTFT', 'FTSS', '']), // 17 %
  Level(number: 40, par: 20, layout: ['TFVF', 'SSTS', 'BVBF', 'VBFB', 'TTSV', '']), // 17 %
  Level(number: 41, par: 21, layout: ['TTBB', 'VSST', 'SBFV', 'FSTV', 'BVFF', '']), // 15 %
  Level(number: 42, par: 22, layout: ['TSSB', 'SVFB', 'FTTT', 'VFSV', 'BVBF', '']), // 12 %
  Level(number: 43, par: 24, layout: ['TFSV', 'BVTS', 'FTBB', 'TFSF', 'VBVS', '']), // 12 %
  Level(number: 44, par: 23, layout: ['VTSV', 'FVST', 'BFFB', 'TFTS', 'SBBV', '']), // 9 %
  Level(number: 45, par: 23, layout: ['BSVT', 'TBFS', 'FVSF', 'VBTT', 'SFBV', '']), // 12 %
  Level(number: 46, par: 23, layout: ['FBSV', 'SFBF', 'BTVV', 'SBTT', 'TVFS', '']), // 9 %
  Level(number: 47, par: 21, layout: ['BSTB', 'FBFF', 'STBS', 'TSFT', '']), // 7 %
  Level(number: 48, par: 23, layout: ['TFTB', 'VBVS', 'VSVT', 'BTFF', 'SBSF', '']), // 3 %
  Level(number: 49, par: 25, layout: ['TVSF', 'BFBT', 'SBFV', 'VSVT', 'BFTS', '']), // 4 %
  Level(number: 50, par: 22, layout: ['TSTB', 'VSFF', 'BVTF', 'SBSF', 'VBTV', '']), // 5 %

  // 51–60
  Level(number: 51, par: 21, layout: ['SVSF', 'BFVT', 'SVTT', 'FBBV', 'SBFT', '']), // 10.1 %
  Level(number: 52, par: 22, layout: ['FSVF', 'BTVS', 'SBTB', 'TFVV', 'TBSF', '']), // 8.3 %
  Level(number: 53, par: 22, layout: ['STSB', 'VBTF', 'BVFF', 'SFBT', 'TVVS', '']), // 7.7 %
  Level(number: 54, par: 23, layout: ['TVTB', 'VBBV', 'SFSB', 'FSFS', 'TVFT', '']), // 6.8 %
  Level(number: 55, par: 24, layout: ['SFBB', 'FVTB', 'STVS', 'TVSB', 'FFTV', '']), // 5.0 %
  Level(number: 56, par: 21, layout: ['VBSS', 'FTSB', 'TVBF', 'BVVS', 'FFTT', '']), // 9.0 %
  Level(number: 57, par: 23, layout: ['STTV', 'TSBB', 'BVFS', 'BVTF', 'VFSF', '']), // 7.0 %
  Level(number: 58, par: 23, layout: ['BFFV', 'FTVT', 'VSTS', 'TBBS', 'VSBF', '']), // 5.9 %
  Level(number: 59, par: 24, layout: ['TBBV', 'FVVV', 'STTS', 'FBFS', 'BSTF', '']), // 4.5 %
  Level(number: 60, par: 26, layout: ['TSFB', 'VFBV', 'FVBS', 'VTST', 'STBF', '']), // 3.1 %

  // 61–70
  Level(number: 61, par: 21, layout: ['TFTT', 'VSSF', 'BBVB', 'BFVS', 'FTVS', '']), // 10.1 %
  Level(number: 62, par: 22, layout: ['SVTB', 'FVFB', 'FFBV', 'TSSB', 'VTST', '']), // 8.3 %
  Level(number: 63, par: 22, layout: ['VFSV', 'TBSF', 'BVTT', 'FTVS', 'SBBF', '']), // 7.7 %
  Level(number: 64, par: 23, layout: ['TBBB', 'VSVT', 'FSTS', 'BFSF', 'TVFV', '']), // 6.7 %
  Level(number: 65, par: 24, layout: ['BFVF', 'BTSS', 'FBFS', 'TVTT', 'VSVB', '']), // 5.0 %
  Level(number: 66, par: 21, layout: ['BFSV', 'VVFB', 'FVFS', 'TBTT', 'BTSS', '']), // 9.0 %
  Level(number: 67, par: 23, layout: ['VTFS', 'BFFB', 'BSBV', 'STVF', 'TVTS', '']), // 7.0 %
  Level(number: 68, par: 23, layout: ['FVBS', 'BTBV', 'VSSF', 'SFVT', 'BTTF', '']), // 5.9 %
  Level(number: 69, par: 24, layout: ['TSSF', 'TFTB', 'VBFV', 'TFVS', 'SVBB', '']), // 4.5 %
  Level(number: 70, par: 26, layout: ['FTVT', 'BSVF', 'SFFB', 'SBTB', 'TSVV', '']), // 3.1 %

  // 71–80
  Level(number: 71, par: 21, layout: ['VBFS', 'FVTT', 'BVST', 'FSBF', 'STBV', '']), // 10.2 %
  Level(number: 72, par: 22, layout: ['FBFF', 'VBSV', 'VFTB', 'TSTS', 'BTVS', '']), // 8.3 %
  Level(number: 73, par: 22, layout: ['SFFB', 'TVTV', 'TBBS', 'TVVB', 'FSSF', '']), // 7.6 %
  Level(number: 74, par: 23, layout: ['BTFV', 'VBVS', 'SSBT', 'TFSB', 'VFTF', '']), // 6.9 %
  Level(number: 75, par: 24, layout: ['BBFT', 'FBTT', 'BVST', 'SFVS', 'SVFV', '']), // 5.0 %
  Level(number: 76, par: 21, layout: ['SVVF', 'SBSB', 'VFSV', 'BFTF', 'TTBT', '']), // 9.0 %
  Level(number: 77, par: 23, layout: ['TBVF', 'BTSV', 'TSFV', 'SFTB', 'FVBS', '']), // 7.0 %
  Level(number: 78, par: 23, layout: ['TVBT', 'BTVB', 'FTSV', 'SFSF', 'BSFV', '']), // 5.9 %
  Level(number: 79, par: 24, layout: ['BFBV', 'FSVB', 'TVTS', 'SSFB', 'VTFT', '']), // 4.5 %
  Level(number: 80, par: 26, layout: ['TSFV', 'STBV', 'SBFV', 'BSTV', 'BTFF', '']), // 3.1 %

  // 81–90
  Level(number: 81, par: 21, layout: ['FVST', 'FSBF', 'BTTT', 'SFBV', 'VSVB', '']), // 10.2 %
  Level(number: 82, par: 22, layout: ['BBTF', 'SVSB', 'VTBV', 'FTSF', 'TFVS', '']), // 8.4 %
  Level(number: 83, par: 22, layout: ['FTTV', 'TFBV', 'BFSF', 'BSBT', 'SVVS', '']), // 7.8 %
  Level(number: 84, par: 23, layout: ['BSTB', 'SVVS', 'VBSV', 'TFFF', 'TFBT', '']), // 6.7 %
  Level(number: 85, par: 24, layout: ['TTFV', 'VBFT', 'TSBS', 'BFVB', 'SVSF', '']), // 5.0 %
  Level(number: 86, par: 21, layout: ['FVBB', 'VTVF', 'TSTS', 'TFSB', 'SBFV', '']), // 9.0 %
  Level(number: 87, par: 23, layout: ['VFTS', 'STBT', 'SVVV', 'BTSF', 'FBFB', '']), // 7.1 %
  Level(number: 88, par: 23, layout: ['VTSB', 'FTVT', 'TSBB', 'FFSV', 'SVFB', '']), // 6.0 %
  Level(number: 89, par: 24, layout: ['FTVS', 'VSTB', 'SFSB', 'VTFF', 'VTBB', '']), // 4.5 %
  Level(number: 90, par: 26, layout: ['BSFS', 'VTFV', 'TBSB', 'TVFT', 'SBVF', '']), // 3.2 %

  // 91–100
  Level(number: 91, par: 21, layout: ['VSFB', 'FTBV', 'STBS', 'TVVF', 'FSTB', '']), // 10.0 %
  Level(number: 92, par: 22, layout: ['FSFT', 'BTTF', 'SBSB', 'VVSV', 'TBVF', '']), // 8.4 %
  Level(number: 93, par: 22, layout: ['STFB', 'VVBV', 'TFTB', 'BSTF', 'FVSS', '']), // 7.8 %
  Level(number: 94, par: 23, layout: ['VBST', 'FTTV', 'SVFB', 'BFVS', 'TFSB', '']), // 6.7 %
  Level(number: 95, par: 24, layout: ['VFST', 'BTSB', 'TVFT', 'FBSV', 'VFBS', '']), // 5.0 %
  Level(number: 96, par: 21, layout: ['VVBS', 'VFTB', 'TFTS', 'FVBS', 'TFSB', '']), // 9.0 %
  Level(number: 97, par: 23, layout: ['VFFF', 'SBSB', 'TVTV', 'FBST', 'BTVS', '']), // 7.1 %
  Level(number: 98, par: 23, layout: ['TFBV', 'BSSV', 'STFB', 'VSTF', 'BVTF', '']), // 5.8 %
  Level(number: 99, par: 24, layout: ['FBTT', 'SVFB', 'FVSF', 'BSVB', 'TTVS', '']), // 4.5 %
  Level(number: 100, par: 26, layout: ['BSBT', 'VBSV', 'BFTT', 'FTFV', 'SVFS', '']), // 3.0 %

  // 101–110
  Level(number: 101, par: 22, layout: ['BTFB', 'TSVF', 'SVSS', 'BFVT', 'VBTF', '']), // 8.4 %
  Level(number: 102, par: 23, layout: ['BBFV', 'SBBV', 'TFTF', 'FTVS', 'SVST', '']), // 6.5 %
  Level(number: 103, par: 23, layout: ['FTVS', 'VBFT', 'STSV', 'BSFB', 'VFBT', '']), // 6.0 %
  Level(number: 104, par: 24, layout: ['FBTV', 'BVSS', 'TSBB', 'VTFT', 'FSVF', '']), // 5.1 %
  Level(number: 105, par: 25, layout: ['FBVS', 'BTST', 'BFTV', 'SVFB', 'VSFT', '']), // 3.3 %
  Level(number: 106, par: 22, layout: ['BBVF', 'SVSF', 'FBST', 'VSBT', 'TVFT', '']), // 7.3 %
  Level(number: 107, par: 24, layout: ['SBFT', 'FTBV', 'VBTB', 'SVVF', 'TFSS', '']), // 5.3 %
  Level(number: 108, par: 24, layout: ['VBST', 'TVBB', 'VSVF', 'FTSF', 'BSTF', '']), // 4.2 %
  Level(number: 109, par: 25, layout: ['FVSV', 'SFBB', 'STVF', 'TVFS', 'TTBB', '']), // 2.8 %
  Level(number: 110, par: 27, layout: ['VFBF', 'TTBV', 'SVTB', 'FSTV', 'BSFS', '']), // 1.5 %

  // 111–120
  Level(number: 111, par: 22, layout: ['VSTV', 'FFTT', 'BFBT', 'SFVS', 'BVSB', '']), // 8.4 %
  Level(number: 112, par: 23, layout: ['BVTT', 'BTST', 'SBFV', 'FSSB', 'VFVF', '']), // 6.7 %
  Level(number: 113, par: 23, layout: ['TFBV', 'BSVF', 'VVFS', 'BSTT', 'FTSB', '']), // 6.0 %
  Level(number: 114, par: 24, layout: ['BFST', 'FBFT', 'STFS', 'SVBV', 'TVVB', '']), // 5.1 %
  Level(number: 115, par: 25, layout: ['FBTS', 'BFSV', 'BVFS', 'VTSF', 'TVTB', '']), // 3.3 %
  Level(number: 116, par: 22, layout: ['VFST', 'STTV', 'TVBB', 'SBFF', 'BFSV', '']), // 7.3 %
  Level(number: 117, par: 24, layout: ['VFVS', 'TSSB', 'FBVV', 'STBF', 'BFTT', '']), // 5.3 %
  Level(number: 118, par: 24, layout: ['TSTF', 'SBFV', 'SVVT', 'BTFS', 'BBFV', '']), // 4.2 %
  Level(number: 119, par: 25, layout: ['VSFT', 'FSBT', 'BFBT', 'VSVS', 'TBVF', '']), // 2.8 %
  Level(number: 120, par: 27, layout: ['VTSB', 'FBTV', 'SFTF', 'TVFS', 'BBSV', '']), // 1.4 %

  // 121–130
  Level(number: 121, par: 22, layout: ['TVSB', 'TBBT', 'SFTF', 'BFSV', 'VSVF', '']), // 8.4 %
  Level(number: 122, par: 23, layout: ['TBVT', 'VBVF', 'STTF', 'VFSB', 'FSBS', '']), // 6.7 %
  Level(number: 123, par: 23, layout: ['FVFS', 'SFFT', 'VVBB', 'BTSV', 'TBTS', '']), // 6.2 %
  Level(number: 124, par: 24, layout: ['TVSF', 'TSBS', 'BFTT', 'FBFV', 'SVVB', '']), // 5.2 %
  Level(number: 125, par: 25, layout: ['TFBS', 'FBVB', 'BTTS', 'VFVF', 'STSV', '']), // 3.3 %
  Level(number: 126, par: 22, layout: ['FSFV', 'FVFB', 'BVSB', 'STTT', 'VBST', '']), // 7.4 %
  Level(number: 127, par: 24, layout: ['FTTV', 'SBTB', 'SFSB', 'TVFS', 'VBVF', '']), // 5.4 %
  Level(number: 128, par: 24, layout: ['SVSB', 'VTFT', 'VFVB', 'TFBB', 'SFTS', '']), // 4.2 %
  Level(number: 129, par: 25, layout: ['VTFS', 'SFBV', 'TFTV', 'SBTV', 'BFSB', '']), // 2.8 %
  Level(number: 130, par: 27, layout: ['BVFV', 'BTSV', 'TSTS', 'FBSB', 'VFTF', '']), // 1.6 %

  // 131–140
  Level(number: 131, par: 22, layout: ['STTV', 'VFBV', 'SVBB', 'FSFF', 'TBST', '']), // 8.4 %
  Level(number: 132, par: 23, layout: ['TBVS', 'FVSB', 'SFFB', 'TTBV', 'VSTF', '']), // 6.5 %
  Level(number: 133, par: 23, layout: ['VTTF', 'SFVV', 'TFBS', 'FVSB', 'SBTB', '']), // 5.8 %
  Level(number: 134, par: 24, layout: ['VSVS', 'TSFS', 'FTBV', 'BVTF', 'FBBT', '']), // 4.9 %
  Level(number: 135, par: 25, layout: ['VFSB', 'BTVV', 'SBSF', 'FTFT', 'TVBS', '']), // 3.3 %
  Level(number: 136, par: 22, layout: ['TBTV', 'FVFS', 'BBST', 'FBSF', 'VTVS', '']), // 7.2 %
  Level(number: 137, par: 24, layout: ['TVTV', 'BSST', 'FBFS', 'VTFV', 'BFBS', '']), // 5.4 %
  Level(number: 138, par: 24, layout: ['VVSF', 'TBFT', 'FSTS', 'SVFV', 'BTBB', '']), // 4.2 %
  Level(number: 139, par: 25, layout: ['VFBV', 'STBT', 'TBSF', 'FVTB', 'SFSV', '']), // 2.7 %
  Level(number: 140, par: 27, layout: ['BVSB', 'FTVB', 'STTS', 'VBVF', 'SFFT', '']), // 1.4 %

  // 141–150
  Level(number: 141, par: 22, layout: ['BTVS', 'VFST', 'FVBF', 'VSTT', 'SBBF', '']), // 8.5 %
  Level(number: 142, par: 23, layout: ['SFBT', 'VTFV', 'FSVB', 'BSFT', 'BVTS', '']), // 6.5 %
  Level(number: 143, par: 23, layout: ['VBFF', 'BTBS', 'FBSV', 'STVV', 'TFTS', '']), // 6.2 %
  Level(number: 144, par: 24, layout: ['SBTB', 'SVFF', 'VSTV', 'BSVB', 'TTFF', '']), // 4.9 %
  Level(number: 145, par: 25, layout: ['FFTB', 'VBSF', 'STSV', 'BSVT', 'VTBF', '']), // 3.3 %
  Level(number: 146, par: 22, layout: ['TSTB', 'SFSF', 'BBFS', 'TVTV', 'FBVV', '']), // 7.4 %
  Level(number: 147, par: 24, layout: ['VBST', 'TSBF', 'SFVS', 'FTBF', 'VBVT', '']), // 5.4 %
  Level(number: 148, par: 24, layout: ['SVFT', 'FBST', 'SFVT', 'VBSF', 'TVBB', '']), // 4.3 %
  Level(number: 149, par: 25, layout: ['TVTV', 'SFSS', 'BTBF', 'SFTB', 'VFVB', '']), // 2.7 %
  Level(number: 150, par: 27, layout: ['SBFB', 'SFVF', 'BTSV', 'TFTV', 'VTBS', '']), // 1.4 %

  // 151–160
  Level(number: 151, par: 23, layout: ['VBST', 'SFTB', 'VVTF', 'FSFB', 'BVTS', '']), // 7.1 %
  Level(number: 152, par: 24, layout: ['VFST', 'SBVV', 'BVTT', 'SFST', 'BBFF', '']), // 4.8 %
  Level(number: 153, par: 24, layout: ['STSF', 'SVBV', 'BSFF', 'TVTB', 'BTVF', '']), // 4.6 %
  Level(number: 154, par: 25, layout: ['FBTS', 'BVBF', 'BFTV', 'VSVT', 'STSF', '']), // 3.6 %
  Level(number: 155, par: 26, layout: ['BTFS', 'TBTS', 'FVVS', 'BFSV', 'FVBT', '']), // 1.8 %
  Level(number: 156, par: 23, layout: ['SFVT', 'TSBT', 'FBSF', 'BTVV', 'FBVS', '']), // 5.8 %
  Level(number: 157, par: 25, layout: ['SBST', 'FSFT', 'FVBS', 'VBTF', 'VVTB', '']), // 3.8 %
  Level(number: 158, par: 25, layout: ['BSBB', 'TVTF', 'FFTF', 'SVSV', 'VBTS', '']), // 2.7 %
  Level(number: 159, par: 26, layout: ['BTTB', 'SFFB', 'VBVS', 'SVTV', 'FTSF', '']), // 1.5 %
  Level(number: 160, par: 28, layout: ['VTBS', 'TSTF', 'SVTB', 'FBVV', 'SFBF', '']), // 1.5 %

  // 161–170
  Level(number: 161, par: 23, layout: ['BBFT', 'STBF', 'TFVV', 'VSBS', 'FSTV', '']), // 7.1 %
  Level(number: 162, par: 24, layout: ['SVFB', 'BSSF', 'VTFS', 'TBVT', 'FBTV', '']), // 4.8 %
  Level(number: 163, par: 24, layout: ['SFSV', 'BTST', 'VBVB', 'BVFF', 'FSTT', '']), // 4.4 %
  Level(number: 164, par: 25, layout: ['FSFB', 'STBS', 'BFBV', 'TVTF', 'VVST', '']), // 3.6 %
  Level(number: 165, par: 26, layout: ['TTFB', 'VSFT', 'BFVS', 'VSSB', 'FBTV', '']), // 1.8 %
  Level(number: 166, par: 23, layout: ['TBSB', 'BFFT', 'FVBF', 'STVV', 'SVTS', '']), // 5.7 %
  Level(number: 167, par: 25, layout: ['FBSF', 'FSBT', 'STVS', 'VTBB', 'TVFV', '']), // 3.7 %
  Level(number: 168, par: 25, layout: ['FBVS', 'TSBF', 'BVTT', 'VBSF', 'TSVF', '']), // 2.7 %
  Level(number: 169, par: 26, layout: ['SVVS', 'TFTV', 'FBFF', 'BTBV', 'TSBS', '']), // 1.5 %
  Level(number: 170, par: 28, layout: ['VTFT', 'FVSB', 'VTBF', 'SBVF', 'BSTS', '']), // 1.5 %

  // 171–180
  Level(number: 171, par: 23, layout: ['VVTF', 'TSFS', 'BTFF', 'VBSB', 'SBVT', '']), // 7.1 %
  Level(number: 172, par: 24, layout: ['TVBS', 'BFFS', 'FTSB', 'VTSV', 'TFVB', '']), // 4.8 %
  Level(number: 173, par: 24, layout: ['STBF', 'TFBS', 'VBVB', 'FSFV', 'VSTT', '']), // 4.4 %
  Level(number: 174, par: 25, layout: ['FTVS', 'FFBB', 'VTBS', 'TVBS', 'TFSV', '']), // 3.6 %
  Level(number: 175, par: 26, layout: ['TSBV', 'BSFV', 'VTBF', 'SVTT', 'BFSF', '']), // 1.8 %
  Level(number: 176, par: 23, layout: ['TVFF', 'BSTV', 'SBBS', 'VTVB', 'SFFT', '']), // 5.7 %
  Level(number: 177, par: 25, layout: ['VFBS', 'TBSF', 'TBTV', 'VTFB', 'FVSS', '']), // 3.7 %
  Level(number: 178, par: 25, layout: ['VBSS', 'TBFV', 'STTF', 'FVBV', 'SFBT', '']), // 2.7 %
  Level(number: 179, par: 26, layout: ['VBTV', 'BSVB', 'TSBF', 'FVST', 'TFSF', '']), // 1.5 %
  Level(number: 180, par: 28, layout: ['STFB', 'TBVT', 'FSFT', 'BVVS', 'SFBV', '']), // 1.4 %

  // 181–190
  Level(number: 181, par: 23, layout: ['TFBS', 'BFTV', 'VTSS', 'BFSV', 'FTVB', '']), // 7.1 %
  Level(number: 182, par: 24, layout: ['TVBS', 'FBVB', 'VFTB', 'FSTV', 'STFS', '']), // 5.5 %
  Level(number: 183, par: 24, layout: ['VTBS', 'BVVF', 'SFTB', 'SBFT', 'TSVF', '']), // 4.4 %
  Level(number: 184, par: 25, layout: ['FSVS', 'VBVV', 'BTTF', 'STFF', 'TBSB', '']), // 3.6 %
  Level(number: 185, par: 26, layout: ['TBFS', 'FVFV', 'FSBT', 'STTS', 'BVVB', '']), // 1.8 %
  Level(number: 186, par: 23, layout: ['BTVB', 'VSTB', 'SVBT', 'FSTF', 'SFFV', '']), // 5.7 %
  Level(number: 187, par: 25, layout: ['SBFF', 'BSFT', 'BVSS', 'VTTV', 'TBFV', '']), // 3.7 %
  Level(number: 188, par: 25, layout: ['FTBS', 'TFSV', 'BTVF', 'BSFV', 'TBVS', '']), // 2.7 %
  Level(number: 189, par: 26, layout: ['FBST', 'TSSF', 'BVBS', 'FFTV', 'VTBV', '']), // 1.4 %
  Level(number: 190, par: 28, layout: ['SFFV', 'FBVB', 'TSFS', 'BTVS', 'VTBT', '']), // 1.6 %

  // 191–200
  Level(number: 191, par: 23, layout: ['TSFS', 'FBSB', 'VTVV', 'SFFT', 'TVBB', '']), // 7.2 %
  Level(number: 192, par: 24, layout: ['STFV', 'VTSS', 'TBFB', 'FBTS', 'BFVV', '']), // 5.5 %
  Level(number: 193, par: 24, layout: ['BFSV', 'VSFF', 'TBTB', 'STVS', 'BVFT', '']), // 4.4 %
  Level(number: 194, par: 25, layout: ['VBTF', 'SSBV', 'BFTV', 'FSTF', 'SVTB', '']), // 3.5 %
  Level(number: 195, par: 26, layout: ['FVVB', 'SFFS', 'BTFT', 'VTSV', 'SBTB', '']), // 1.7 %
  Level(number: 196, par: 23, layout: ['FTSB', 'TFBT', 'VBFS', 'BSSV', 'VVTF', '']), // 5.7 %
  Level(number: 197, par: 25, layout: ['BSFT', 'VBTB', 'SSVF', 'FVTV', 'SFTB', '']), // 3.7 %
  Level(number: 198, par: 25, layout: ['TSVB', 'TBFS', 'FFBS', 'SVTV', 'BVTF', '']), // 2.7 %
  Level(number: 199, par: 26, layout: ['FVBF', 'TFSB', 'SVST', 'BVFT', 'SBTV', '']), // 1.4 %
  Level(number: 200, par: 30, layout: ['VBTV', 'FVBV', 'SFTS', 'BSTF', 'TFSB', '']), // 1.6 %
];
