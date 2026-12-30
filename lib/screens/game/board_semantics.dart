import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../game/engine/game_state.dart';
import '../../game/engine/mechanics.dart';
import '../../game/flame/ball_sort_game.dart';

/// VoiceOver / TalkBack texts for the board. Hidden balls are always just
/// "gizemli top": the description never gives their real type away.
abstract final class BoardCopy {
  static const mystery = 'gizemli top';

  static String bottle(GameState state, int index, {bool selected = false}) {
    final parts = <String>['Şişe ${index + 1}'];
    final balls = state.bottles[index];
    if (balls.isEmpty) {
      parts.add('boş');
    } else {
      // Bottom to top, equal neighbours grouped: "2 basketbol, gizemli top".
      final names = [
        for (var k = 0; k < balls.length; k++) state.isHidden(index, k) ? mystery : balls[k].displayName.toLowerCase(),
      ];
      final groups = <String>[];
      for (var k = 0; k < names.length;) {
        var n = 1;
        while (k + n < names.length && names[k + n] == names[k]) {
          n++;
        }
        groups.add(n == 1 ? names[k] : '$n ${names[k]}');
        k += n;
      }
      parts.add('alttan üste: ${groups.join(', ')}');
      if (state.isComplete(index)) parts.add('tamamlandı');
    }
    final m = state.modifiers[index];
    if (m is LockModifier && state.isBlocked(index)) {
      parts.add('kilitli, ${m.key.displayName.toLowerCase()} topları tamamlanınca açılır');
    } else if (m is IceModifier && state.isBlocked(index)) {
      parts.add('buzlu, ${m.remaining(state)} hamle sonra çözülür');
    }
    if (selected) parts.add('seçili');
    return parts.join('. ');
  }

  static String announce(MechanicEvent event) => switch (event) {
    MechanicEvent.reveal => 'Gizemli top açıldı',
    MechanicEvent.unlock => 'Kilit açıldı',
    MechanicEvent.iceCrack => 'Buz çatladı',
    MechanicEvent.iceBreak => 'Buz kırıldı',
    MechanicEvent.lockedTap => 'Şişe kilitli',
    MechanicEvent.frozenTap => 'Şişe buzlu',
  };
}

/// Puts one accessible button over every bottle of [game] (the canvas
/// itself has no semantics). Touches pass through to the board; screen
/// reader users double-tap a bottle to select it or move onto it.
class BoardSemantics extends StatefulWidget {
  const BoardSemantics({super.key, required this.game, required this.child});

  final BallSortGame game;
  final Widget child;

  @override
  State<BoardSemantics> createState() => _BoardSemanticsState();
}

class _BoardSemanticsState extends State<BoardSemantics> {
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.game.boardRevision.addListener(_changed);
  }

  @override
  void didUpdateWidget(BoardSemantics old) {
    super.didUpdateWidget(old);
    if (old.game != widget.game) {
      old.game.boardRevision.removeListener(_changed);
      widget.game.boardRevision.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.game.boardRevision.removeListener(_changed);
    super.dispose();
  }

  // The board changes during layout and game ticks: rebuild after the frame.
  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final state = game.engine.state;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(child: widget.child),
        if (game.boardReady)
          IgnorePointer(
            child: Stack(
              children: [
                for (var i = 0; i < state.bottleCount; i++)
                  Positioned.fromRect(
                    rect: game.bottleRect(i),
                    child: Semantics(
                      container: true,
                      button: true,
                      selected: game.engine.selected == i,
                      label: BoardCopy.bottle(state, i, selected: game.engine.selected == i),
                      onTapHint: game.engine.selected == null ? 'Topu seç' : 'Topu buraya taşı',
                      onTap: () => game.tapBottle(i),
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Reads a mechanic event aloud when a screen reader is on.
void announceMechanic(BuildContext context, MechanicEvent event) {
  if (!MediaQuery.of(context).accessibleNavigation) return;
  SemanticsService.sendAnnouncement(View.of(context), BoardCopy.announce(event), Directionality.of(context));
}
