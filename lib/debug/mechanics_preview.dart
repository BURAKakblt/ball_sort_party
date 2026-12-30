import 'dart:async';
import 'dart:math' as math;

import 'package:flame/game.dart';
import 'package:flutter/material.dart';

import '../app.dart';
import '../audio/audio_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/backgrounds.dart';
import '../core/widgets/game_button.dart';
import '../data/player_progress.dart';
import '../data/progress_store.dart';
import '../game/engine/ball_type.dart';
import '../game/engine/game_engine.dart';
import '../game/engine/mechanics.dart';
import '../game/flame/ball_sort_game.dart';
import '../game/levels/level.dart';
import '../game/render/ball_painter.dart';
import '../screens/game/board_semantics.dart';
import '../screens/game/mechanic_tutorial.dart';

/// DEVELOPER ONLY: previews the 1.1 balls and mechanics on real, playable
/// boards. Started from its own entry point (lib/main_preview.dart), never
/// from the app. It uses an in-memory save, no Firebase and no ads, so it can
/// not touch a player's progress, coins or lives.
class MechanicsPreviewApp extends StatelessWidget {
  const MechanicsPreviewApp({
    super.key,
    required this.progress,
    required this.audio,
    this.initialPage = 0,
    this.initialBoard = 0,
    this.autoplay = false,
    this.autoplaySteps = -1,
    this.theme,
  });

  final PlayerProgress progress;
  final AudioService audio;
  final int initialPage;
  final int initialBoard;

  /// Plays the selected board's script on open (screenshots).
  final bool autoplay;

  /// Moves of the demo to play on open (-1 = all of them).
  final int autoplaySteps;
  final ThemeData? theme;

  @override
  Widget build(BuildContext context) => AppScope(
    progress: progress,
    audio: audio,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Ball Sort Party — Ön İzleme',
      theme: theme ?? AppTheme.dark,
      home: MechanicsPreviewScreen(
        initialPage: initialPage,
        initialBoard: initialBoard,
        autoplay: autoplay,
        autoplaySteps: autoplaySteps,
      ),
    ),
  );
}

/// Save store that lives only in memory (lost when the preview closes).
class MemoryProgressStore implements ProgressStore {
  final _data = <String, String>{};

  @override
  String? read(String key) => _data[key];

  @override
  Future<bool> write(String key, String value) async {
    _data[key] = value;
    return true;
  }

  @override
  Future<void> remove(String key) async => _data.remove(key);
}

/// One demo board.
class PreviewBoard {
  const PreviewBoard(this.title, this.note, this.level, {this.script = const []});

  final String title;
  final String note;
  final Level level;

  /// Moves played by "OTOMATİK" to show the mechanic without tapping.
  final List<(int, int)> script;
}

const _lockW = LockModifier(BallType.bowling);

/// Playable demo boards (all solvable).
const previewBoards = [
  PreviewBoard(
    'Yeni toplar',
    'Bowling, golf, bilardo ve Amerikan futbolu: oynayıp iniş seslerini dinle.',
    Level(number: 1, par: 0, layout: ['WGPA', 'AWGP', 'PAWG', 'GPAW', '', '']),
    script: [(0, 4), (1, 5), (0, 5)],
  ),
  PreviewBoard(
    'Gizemli top',
    'Üstteki topu kaldır: altındaki top açılır. Geri alınca yeniden gizlenmez.',
    Level(
      number: 2,
      par: 0,
      layout: ['BFBF', 'FBFB', '', ''],
      mechanics: LevelMechanics(hidden: [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2)]),
    ),
    script: [(0, 2), (1, 3), (0, 3)],
  ),
  PreviewBoard(
    'Kilitli şişe',
    'Son bowling topunu yerleştir: zincirler kırılır, kilit açılır.',
    Level(
      number: 3,
      par: 0,
      layout: ['WWW', 'GAGA', 'W', 'AGAG', ''],
      mechanics: LevelMechanics(modifiers: {4: _lockW}),
    ),
    script: [(2, 0)],
  ),
  PreviewBoard(
    'Buzlu şişe',
    'Her geçerli hamle buzu çatlatır; 3 hamlede kırılır. Geri al: yeniden donar.',
    Level(
      number: 4,
      par: 0,
      layout: ['PPBB', 'BBPP', '', ''],
      mechanics: LevelMechanics(modifiers: {3: IceModifier(3)}),
    ),
    script: [(0, 2), (2, 0), (0, 2)],
  ),
  PreviewBoard(
    'Üçü bir arada',
    'Gizemli toplar, buz (3 hamle) ve tenis kilidi aynı tahtada.',
    Level(
      number: 5,
      par: 0,
      layout: ['FBFB', 'BFTF', 'TSTB', 'SS', '', 'ST', '', ''],
      mechanics: LevelMechanics(
        hidden: [(0, 0), (1, 1), (2, 1)],
        modifiers: {4: IceModifier(3), 6: LockModifier(BallType.tennis)},
      ),
    ),
    // Thaws the ice on the 3rd move, the 4th reveals a mystery ball.
    script: [(0, 7), (2, 7), (1, 0), (1, 5)],
  ),
];

class MechanicsPreviewScreen extends StatefulWidget {
  const MechanicsPreviewScreen({
    super.key,
    this.initialPage = 0,
    this.initialBoard = 0,
    this.autoplay = false,
    this.autoplaySteps = -1,
  });

  final int initialPage;
  final int initialBoard;
  final bool autoplay;
  final int autoplaySteps;

  @override
  State<MechanicsPreviewScreen> createState() => _MechanicsPreviewScreenState();
}

class _MechanicsPreviewScreenState extends State<MechanicsPreviewScreen> {
  late int _page = widget.initialPage;

  static const _pages = ['Toplar', 'Tahtalar', 'Sesler', 'Kartlar'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: [
                    const Icon(Icons.science_rounded, color: AppColors.turquoise),
                    const SizedBox(width: 4),
                    const Text('ÖN İZLEME', style: AppText.label),
                    for (var i = 0; i < _pages.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: ChoiceChip(
                          label: Text(_pages[i]),
                          selected: _page == i,
                          onSelected: (_) => setState(() => _page = i),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: switch (_page) {
                  0 => const BallGalleryPage(),
                  1 => PreviewBoardsPage(
                    initialBoard: widget.initialBoard,
                    autoplay: widget.autoplay,
                    autoplaySteps: widget.autoplaySteps,
                  ),
                  2 => const SoundsPage(),
                  _ => const TutorialCardsPage(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// All nine balls at board sizes (large, typical, crowded iPhone SE).
class BallGalleryPage extends StatelessWidget {
  const BallGalleryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = AppScope.audioOf(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final size in [72.0, 44.0, 22.0]) ...[
          Text('Çap ${size.round()} px', style: AppText.body),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final t in BallType.values)
                GestureDetector(
                  onTap: () => audio.playLand(t),
                  child: Column(
                    children: [
                      BallView(t, size: size),
                      if (size > 40) Text(t.displayName, style: AppText.body.copyWith(fontSize: 11)),
                    ],
                  ),
                ),
              SizedBox(width: size, height: size, child: CustomPaint(painter: _MysteryPainter())),
            ],
          ),
          const SizedBox(height: 16),
        ],
        const Text('Topa dokun: iniş sesi. Son top gizemli top.', style: AppText.body),
      ],
    );
  }
}

class _MysteryPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    BallArt.drawMystery(canvas, size.width * 0.47);
  }

  @override
  bool shouldRepaint(_MysteryPainter old) => false;
}

/// Real boards running the real engine and renderer.
class PreviewBoardsPage extends StatefulWidget {
  const PreviewBoardsPage({super.key, this.initialBoard = 0, this.autoplay = false, this.autoplaySteps = -1});

  final int initialBoard;
  final bool autoplay;
  final int autoplaySteps;

  @override
  State<PreviewBoardsPage> createState() => _PreviewBoardsPageState();
}

class _PreviewBoardsPageState extends State<PreviewBoardsPage> {
  late int _board = widget.initialBoard;
  late BallSortGame _game = _newGame();
  int _epoch = 0;
  Timer? _auto;

  @override
  void initState() {
    super.initState();
    if (widget.autoplay) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoplay(steps: widget.autoplaySteps));
    }
  }

  static const _sounds = {
    MechanicEvent.reveal: Sfx.reveal,
    MechanicEvent.lockedTap: Sfx.lockTap,
    MechanicEvent.unlock: Sfx.unlock,
    MechanicEvent.iceCrack: Sfx.iceCrack,
    MechanicEvent.iceBreak: Sfx.iceBreak,
    MechanicEvent.frozenTap: Sfx.iceCrack,
  };

  BallSortGame _newGame() {
    final audio = AppScope.audioOf(context);
    final progress = AppScope.read(context);
    return BallSortGame(
      engine: GameEngine(previewBoards[_board].level.createState()),
      hapticsEnabled: () => progress.hapticsOn,
      reduceMotion: () => progress.reduceMotion,
      listener: BoardListener(
        onChanged: () => setState(() {}),
        onSelected: () => audio.play(Sfx.select),
        onInvalid: (r) {
          if (r != InvalidReason.locked && r != InvalidReason.frozen) audio.play(Sfx.invalid);
        },
        onBallLanded: audio.playLand,
        onBottleCompleted: () => audio.play(Sfx.bottleComplete),
        onWinStarted: () => audio.play(Sfx.win),
        onMechanic: (e) {
          final s = _sounds[e];
          if (s != null) audio.play(s);
        },
        onBlocked: (bottle, reason) {
          final m = _game.engine.state.modifiers[bottle];
          final text = switch (m) {
            LockModifier(:final key) => MechanicCopy.lockedHint(key),
            final IceModifier ice => MechanicCopy.frozenHint(ice.remaining(_game.engine.state)),
            null => '',
          };
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(text, textAlign: TextAlign.center)));
        },
      ),
    );
  }

  void _restart({int? board}) {
    _auto?.cancel();
    setState(() {
      if (board != null) _board = board;
      _epoch++;
      _game = _newGame();
    });
  }

  void _autoplay({int steps = -1}) {
    _restart();
    final all = previewBoards[_board].script;
    final script = steps < 0 ? all : all.take(steps).toList();
    var i = 0;
    _auto = Timer.periodic(const Duration(milliseconds: 900), (t) {
      if (i >= script.length || !mounted) return t.cancel();
      final (from, to) = script[i++];
      _game
        ..tapBottle(from)
        ..tapBottle(to);
    });
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = previewBoards[_board];
    final p = AppScope.of(context);
    final boardChips = [
      for (var i = 0; i < previewBoards.length; i++)
        ChoiceChip(
          label: Text(previewBoards[i].title),
          selected: _board == i,
          onSelected: (_) => _restart(board: i),
        ),
    ];
    Widget button(String label, IconData icon, VoidCallback onPressed, {bool navy = false}) => GameButton(
      label: label,
      icon: icon,
      height: 40,
      fontSize: 13,
      palette: navy ? ButtonPalette.navy : ButtonPalette.turquoise,
      onPressed: onPressed,
    );
    final buttons = [
      button('YENİDEN', Icons.replay_rounded, _restart),
      button('OTOMATİK', Icons.play_arrow_rounded, _autoplay),
      button('GERİ AL', Icons.undo_rounded, () => _game.undo(), navy: true),
      button('+ŞİŞE', Icons.add_rounded, () => _game.addExtraBottle(), navy: true),
    ];
    final toggles = Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        FilterChip(label: const Text('Az hareket'), selected: p.reduceMotion, onSelected: (v) => p.setReduceMotion(v)),
        FilterChip(label: const Text('Titreşim'), selected: p.hapticsOn, onSelected: (v) => p.setHaptics(v)),
      ],
    );
    final note = Text(b.note, style: AppText.body, textAlign: TextAlign.center);
    // The board always gets its own box: controls never sit on top of it.
    final board = BoardSemantics(
      game: _game,
      child: GameWidget(key: ValueKey(_epoch), game: _game),
    );
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth > c.maxHeight * 1.2) {
          // Landscape: board on the left, everything else in a side panel.
          return Row(
            children: [
              Expanded(child: board),
              SizedBox(
                width: math.min(300, c.maxWidth * 0.36),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(0, 4, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(spacing: 6, runSpacing: 6, children: boardChips),
                      const SizedBox(height: 8),
                      note,
                      const SizedBox(height: 10),
                      for (final btn in buttons) Padding(padding: const EdgeInsets.only(bottom: 8), child: btn),
                      toggles,
                    ],
                  ),
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [for (final chip in boardChips) Padding(padding: const EdgeInsets.only(right: 6), child: chip)],
              ),
            ),
            Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: note),
            Expanded(child: board),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Column(
                children: [
                  for (final pair in [buttons.sublist(0, 2), buttons.sublist(2)])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [Expanded(child: pair[0]), const SizedBox(width: 8), Expanded(child: pair[1])],
                      ),
                    ),
                  toggles,
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Every effect and landing sound, replayable.
class SoundsPage extends StatelessWidget {
  const SoundsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = AppScope.audioOf(context);
    final p = AppScope.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Efektler', style: AppText.label),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in Sfx.values) ActionChip(label: Text(s.name), onPressed: () => audio.play(s)),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(child: Text('İniş sesleri', style: AppText.label)),
            FilterChip(
              label: const Text('Tek darbe (az hareket)'),
              selected: p.reduceMotion,
              onSelected: (v) => p.setReduceMotion(v),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in BallType.values)
              ActionChip(
                avatar: BallView(t, size: 20, shadow: false),
                label: Text(t.displayName),
                onPressed: () => audio.playLand(t),
              ),
          ],
        ),
      ],
    );
  }
}

/// The first-encounter cards, shown again on demand.
class TutorialCardsPage extends StatelessWidget {
  const TutorialCardsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppScope.read(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final e in MechanicCopy.tutorials.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: GameButton(
              label: e.value.title.toUpperCase(),
              icon: Icons.school_rounded,
              onPressed: () => showMechanicTutorials(
                context,
                Level(number: 1, par: 0, layout: const [''], mechanics: _only(e.key)),
                _ForgetfulProgress(p, e.key),
              ),
            ),
          ),
      ],
    );
  }

  static LevelMechanics _only(String kind) => switch (kind) {
    'ice' => const LevelMechanics(modifiers: {0: IceModifier(3)}),
    'lock' => const LevelMechanics(modifiers: {0: LockModifier(BallType.basketball)}),
    _ => const LevelMechanics(hidden: [(0, 0)]),
  };
}

/// Lets the preview show a card again although it was already seen.
class _ForgetfulProgress implements PlayerProgress {
  _ForgetfulProgress(this._p, this._kind);

  final PlayerProgress _p;
  final String _kind;

  @override
  bool hasSeenTutorial(String mechanic) => mechanic != _kind && _p.hasSeenTutorial(mechanic);

  @override
  void markTutorialSeen(String mechanic) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
