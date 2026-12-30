import '../level.dart';

/// Levels 101–150 (temporary data, regenerated with the mechanics generator).
/// Layouts are bottom → top. B = Basketbol, F = Futbol, S = Beyzbol,
/// T = Tenis, V = Voleybol. The trailing comment is the win rate of a
/// SIMULATED casual player (`difficulty.dart`), not real player data.
const List<Level> kLevels101to150 = [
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
];
