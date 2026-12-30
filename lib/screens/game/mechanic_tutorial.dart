import 'package:flutter/material.dart';

import '../../core/widgets/game_dialog.dart';
import '../../data/player_progress.dart';
import '../../game/engine/ball_type.dart';
import '../../game/engine/mechanics.dart';
import '../../game/flame/components/mechanic_overlays.dart';
import '../../game/levels/level.dart';
import '../../game/render/ball_painter.dart';

/// Player-facing texts of the mechanics. The app has no localization
/// framework yet (all copy is Turkish in code); keeping these together makes
/// moving them into one later a single step.
abstract final class MechanicCopy {
  static const tutorials = {
    LevelMechanics.mysteryKind: (
      title: 'Altında ne saklı?',
      message: 'Üstündeki topları kaldır ve gizemli topu keşfet!',
    ),
    'ice': (title: 'Buzları kır!', message: 'Geçerli hamleler yaparak buzlu şişeyi çöz.'),
    'lock': (title: 'Kilidi aç!', message: 'Kilidin üzerindeki top türünü tamamla.'),
  };

  static const gotIt = 'ANLADIM';

  static String lockedHint(BallType key) => '${key.displayName} toplarını tamamlayarak kilidi aç!';

  static String frozenHint(int remaining) => remaining == 1
      ? 'Buzlu şişe: 1 hamle sonra çözülecek'
      : 'Buzlu şişe: $remaining hamle sonra çözülecek';
}

/// Shows the tutorial card of every mechanic in [level] the player hasn't
/// seen yet, one after another. Keyed by mechanic, not by level number, so
/// it follows a mechanic wherever it first appears.
Future<void> showMechanicTutorials(BuildContext context, Level level, PlayerProgress progress) async {
  for (final kind in level.mechanics.kinds) {
    final copy = MechanicCopy.tutorials[kind];
    if (copy == null || progress.hasSeenTutorial(kind)) continue;
    if (!context.mounted) return;
    await showGameDialog<bool>(
      context,
      title: copy.title,
      message: copy.message,
      header: MechanicIcon(kind, key: ValueKey('tutorial-$kind')),
      actions: const [DialogAction(MechanicCopy.gotIt, true, icon: Icons.check_rounded)],
    );
    progress.markTutorialSeen(kind); // also when dismissed by tapping outside
  }
}

/// Large illustration of a mechanic for its tutorial card.
class MechanicIcon extends StatelessWidget {
  const MechanicIcon(this.kind, {super.key, this.size = 96});

  final String kind;
  final double size;

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: size, child: CustomPaint(painter: _MechanicIconPainter(kind)));
}

class _MechanicIconPainter extends CustomPainter {
  _MechanicIconPainter(this.kind);

  final String kind;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    canvas.translate(size.width / 2, size.height / 2);
    switch (kind) {
      case LevelMechanics.mysteryKind:
        BallArt.drawShadow(canvas, r * 0.8);
        BallArt.drawMystery(canvas, r * 0.8);
      case 'lock':
        final w = r * 1.5;
        final lock = LockOverlay.forSize(w, w * 3.7);
        canvas.translate(-lock.lockCenter.dx, -lock.lockCenter.dy + r * 0.1);
        lock.paint(canvas, BallType.basketball, chains: false);
      case 'ice':
        final w = r * 1.1, h = r * 1.8;
        canvas.translate(-w / 2, -h / 2);
        final body = Path()
          ..moveTo(0, 0)
          ..lineTo(0, h - w / 2)
          ..arcToPoint(Offset(w, h - w / 2), radius: Radius.circular(w / 2), clockwise: false)
          ..lineTo(w, 0)
          ..close();
        canvas.drawPath(body, Paint()..color = const Color(0x33FFFFFF));
        IceOverlay.forSize(w, h, body).paint(canvas, remaining: 3, total: 4, counter: false);
        canvas.drawPath(
          body,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0xCCFFFFFF),
        );
    }
  }

  @override
  bool shouldRepaint(_MechanicIconPainter old) => old.kind != kind;
}
