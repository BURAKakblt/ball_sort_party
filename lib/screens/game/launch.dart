import 'package:flutter/material.dart';

import '../../app.dart';
import '../../game/levels/level_data.dart';
import '../../game/levels/level_variant.dart';
import 'game_screen.dart';
import 'out_of_lives_screen.dart';

/// Opens [levelNumber], or the out-of-lives screen when no lives are left.
/// A saved attempt (PLAYING or FAILED) can be reopened after an unexpected
/// termination: a FAILED one shows the rescue screen. Explicitly choosing the
/// main menu abandons the temporary attempt before the next entry.
void startLevel(
  BuildContext context,
  int levelNumber, {
  bool replace = false,
  bool fresh = false,
}) {
  final progress = AppScope.read(context);
  final nav = Navigator.of(context);
  final base = kLevels[levelNumber - 1];
  final hasSavedRun = progress.runFor(levelNumber) != null;
  if (fresh) progress.abandonRun(levelNumber);
  final level = (fresh || !hasSavedRun)
      ? LevelVariantFactory.forNewAttempt(base)
      : base;
  final Widget page = progress.canStartLevel(levelNumber)
      ? GameScreen(level: level)
      : const OutOfLivesScreen();
  replace ? nav.pushReplacement(GameRoute(page)) : nav.push(GameRoute(page));
}
