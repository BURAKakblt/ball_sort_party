import '../level.dart';

/// Levels 51–100 (temporary data, regenerated with the mechanics generator).
/// Layouts are bottom → top. B = Basketbol, F = Futbol, S = Beyzbol,
/// T = Tenis, V = Voleybol. The trailing comment is the win rate of a
/// SIMULATED casual player (`difficulty.dart`), not real player data.
const List<Level> kLevels51to100 = [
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
];
