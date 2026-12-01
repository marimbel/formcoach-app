import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../coach/coach_client.dart';
import '../coach/session_controller.dart';
import '../models/app_config.dart';
import '../models/app_settings.dart';
import '../models/form_errors.dart';
import '../theme.dart';
import '../vision/form_classifier.dart';
import '../widgets/exercise_figure.dart';
import '../widgets/pose_painter.dart';
import 'summary_screen.dart';
import 'trainer_screen.dart';

/// Mockup screen 2: Camera / Live Feedback.
class LiveScreen extends StatefulWidget {
  final LabelsConfig config;
  final ExerciseConfig ex;
  final FormClassifier? classifier;
  final AppSettings settings;
  const LiveScreen({super.key, required this.config, required this.ex, required this.classifier, required this.settings});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  late final SessionController s;
  bool _ending = false;

  @override
  void initState() {
    super.initState();
    final st = widget.settings;
    s = SessionController(
      config: widget.config,
      ex: widget.ex,
      classifier: widget.classifier,
      coachModel: st.coachModel,
      scenario: st.scenario,
      audioEnabled: st.audioFeedback,
      preferFrontCamera: st.frontCamera,
    );
    s.start();
  }

  @override
  void dispose() {
    s.dispose();
    super.dispose();
  }

  Future<void> _end() async {
    if (_ending) return;
    setState(() => _ending = true);
    final path = await s.finish();
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => SessionSummaryScreen(log: s.log.toJson(), savedPath: path, client: s.coach)),
      result: true,
    );
  }

  /// Between-set coach: Gemini reviews the whole set, then a rest timer counts down.
  Future<void> _endSet() async {
    if (_ending || s.setReps == 0) return;
    final future = s.endSet();
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      builder: (ctx) => _RestSheet(setIndex: s.setIndex, reps: s.setReps, summary: future),
    );
    if (!mounted) return;
    if (action == 'end') {
      _end();
    } else {
      SetSummary? last;
      try {
        last = await future;
      } catch (_) {}
      s.startNextSet(last);
    }
  }

  Future<void> _pauseSheet() async {
    s.pause();
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Paused', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('${s.reps} reps so far'),
            const SizedBox(height: 20),
            FilledButton.icon(onPressed: () => Navigator.pop(ctx, 'resume'), icon: const Icon(Icons.play_arrow), label: const Text('Resume')),
            if (s.setReps > 0) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => Navigator.pop(ctx, 'set'),
                icon: const Icon(Icons.timer_outlined),
                label: const Text('End set & rest'),
              ),
            ],
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => Navigator.pop(ctx, 'end'),
              icon: const Icon(Icons.stop),
              label: const Text('End session'),
            ),
          ]),
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'end') {
      _end();
    } else if (action == 'set') {
      _endSet();
    } else {
      s.resume();
    }
  }

  void _toggleAudio() {
    final on = !s.audioEnabled;
    s.setAudio(on);
    widget.settings.setAudio(on);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_ending) _pauseSheet();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ListenableBuilder(
          listenable: s,
          builder: (context, _) => Stack(children: [
            Positioned.fill(child: _camera()),
            // soft gradients so overlays stay readable on bright scenes
            const Positioned(top: 0, left: 0, right: 0, height: 140, child: _Fade(top: true)),
            const Positioned(bottom: 0, left: 0, right: 0, height: 300, child: _Fade(top: false)),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(children: [
                  _topBar(),
                  if (s.needsReposition) ...[const SizedBox(height: 12), _repositionBanner()],
                  if (s.paused) ...[const SizedBox(height: 12), const _Pill(text: 'Paused', dark: true)],
                  if (!s.paused && !s.inCountdown && !s.needsReposition && s.isMoving) ...[
                    const SizedBox(height: 12),
                    const _Pill(text: 'Hold still to begin', dark: true),
                  ],
                  if (s.showLiveCue && !s.paused && !s.inCountdown) ...[
                    const SizedBox(height: 16),
                    _LiveCueBanner(text: s.liveCue!.cue),
                  ],
                  const Spacer(),
                  if (s.inCountdown && !s.paused) ...[
                    _CountdownOverlay(seconds: s.countdownRemaining, onSkip: s.skipCountdown),
                    const Spacer(),
                  ],
                  _alertCard(context),
                  const SizedBox(height: 12),
                  if (s.setReps > 0 && !s.paused) ...[
                    Align(
                      alignment: Alignment.centerRight,
                      child: _SmallButton(icon: Icons.timer_outlined, label: 'End set', onTap: _endSet),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _controls(),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _camera() {
    if (s.cameraError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(s.cameraError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
        ),
      );
    }
    final c = s.controller;
    if (c == null || !c.value.isInitialized || c.value.previewSize == null) {
      return const Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: Colors.white),
          SizedBox(height: 12),
          Text('Starting camera…', style: TextStyle(color: Colors.white)),
        ]),
      );
    }
    final ps = c.value.previewSize!; // landscape sensor size; the app is portrait-only
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: ps.height,
          height: ps.width,
          child: CameraPreview(
            c,
            child: CustomPaint(
              painter: PosePainter(
                pose: s.landmarks,
                imageSize: s.uprightSize,
                mirror: s.isFrontCamera,
                highlight: jointsFor(s.lastReply?.action == 'coach' ? s.lastReply?.error : null),
                requiredJoints: widget.ex.requiredLandmarks,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Row(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Theme(
            data: buildTheme(Brightness.light),
            child: ExerciseFigure(exercise: widget.ex.id, size: 30),
          ),
          const SizedBox(width: 8),
          Text(_name(widget.ex), style: const TextStyle(color: Colors.black, fontSize: 16, fontWeight: FontWeight.w600)),
        ]),
      ),
      const Spacer(),
      if (s.coachBusy)
        const Padding(
          padding: EdgeInsets.only(right: 10),
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
        ),
      Semantics(
        label: 'Set ${s.setIndex}, ${s.setReps} reps',
        child: _Pill(text: s.setIndex > 1 ? 'Set ${s.setIndex} · Rep ${s.setReps}' : 'Rep: ${s.setReps}', dark: true),
      ),
    ]);
  }

  Widget _repositionBanner() {
    final fc = context.fc;
    return _AlertShell(
      background: fc.infoSoft,
      border: fc.info,
      icon: Icon(Icons.open_with, color: fc.info),
      title: "I can't see you clearly",
      titleColor: fc.info,
      body: widget.ex.cameraHint,
    );
  }

  Widget _alertCard(BuildContext context) {
    final fc = context.fc;
    final r = s.lastReply;
    if (s.inCountdown) {
      return _AlertShell(
        background: fc.card,
        border: fc.cardBorder,
        icon: Icon(Icons.directions_walk, color: Theme.of(context).colorScheme.primary),
        title: 'Get in position',
        body: widget.ex.cameraHint,
      );
    }
    if (r == null) {
      return _AlertShell(
        background: fc.card,
        border: fc.cardBorder,
        icon: Icon(Icons.fitness_center, color: Theme.of(context).colorScheme.primary),
        title: s.reps == 0 ? 'Do your first rep' : 'Analyzing your form…',
        body: s.modelALoaded
            ? 'Feedback appears after each rep.'
            : 'Counting reps. Form feedback needs the form model, which isn\'t installed yet.',
      );
    }
    switch (r.action) {
      case 'coach':
        final info = infoFor(r.error);
        return _AlertShell(
          background: fc.dangerSoft,
          border: fc.danger,
          icon: Icon(Icons.error, color: fc.danger, size: 30),
          title: info.title,
          titleColor: fc.danger,
          body: r.cue,
          footer: _source(r),
          onTap: r.error == null ? null : () => _openTrainer(r),
          trailing: r.error == null ? null : 'See correct form',
        );
      case 'praise':
        return _AlertShell(
          background: fc.successSoft,
          border: fc.success,
          icon: Icon(Icons.check_circle, color: fc.success, size: 30),
          title: 'Good rep!',
          titleColor: fc.success,
          body: r.cue,
          footer: _source(r),
        );
      case 'reposition':
        return _AlertShell(
          background: fc.infoSoft,
          border: fc.info,
          icon: Icon(Icons.open_with, color: fc.info, size: 30),
          title: 'Adjust the camera',
          titleColor: fc.info,
          body: r.cue,
          footer: _source(r),
        );
      default: // hold
        return _AlertShell(
          background: fc.card,
          border: fc.cardBorder,
          icon: Icon(Icons.visibility_outlined, color: Theme.of(context).colorScheme.primary, size: 30),
          title: 'Keep going',
          body: 'Still watching your form.',
          footer: _source(r),
        );
    }
  }

  String _source(CoachReply r) {
    if (r.source.startsWith('gemini-')) return 'Coach: Gemini (${r.source.substring(7)})';
    if (r.source == 'mock') return 'Coach: rules';
    return 'Coach: offline';
  }

  void _openTrainer(CoachReply r) {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => TrainerScreen.fromReply(client: s.coach, exercise: widget.ex.id, reply: r)));
  }

  Widget _controls() {
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      _RoundButton(icon: Icons.cameraswitch_outlined, tooltip: 'Switch camera', onTap: s.switchCamera),
      Semantics(
        button: true,
        label: s.paused ? 'Resume' : 'Pause',
        child: GestureDetector(
          onTap: _ending ? null : (s.paused ? s.resume : _pauseSheet),
          child: Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: brandGreen,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 4),
            ),
            child: Icon(s.paused ? Icons.play_arrow : Icons.pause, color: Colors.white, size: 40),
          ),
        ),
      ),
      _RoundButton(
        icon: s.audioEnabled ? Icons.volume_up : Icons.volume_off,
        tooltip: s.audioEnabled ? 'Mute spoken feedback' : 'Turn on spoken feedback',
        onTap: _toggleAudio,
      ),
    ]);
  }
}

String _name(ExerciseConfig ex) => switch (ex.id) {
      'squat' => 'Squat',
      'lunge' => 'Lunge',
      'push_up' => 'Push-up',
      _ => ex.display,
    };

class _AlertShell extends StatelessWidget {
  final Color background, border;
  final Widget icon;
  final String title, body;
  final Color? titleColor;
  final String? footer, trailing;
  final VoidCallback? onTap;
  const _AlertShell({
    required this.background,
    required this.border,
    required this.icon,
    required this.title,
    required this.body,
    this.titleColor,
    this.footer,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: background,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: border.withValues(alpha: 0.5))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            icon,
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: titleColor ?? cs.onSurface)),
                const SizedBox(height: 4),
                Text(body, style: TextStyle(fontSize: 15.5, color: cs.onSurface)),
                if (footer != null || trailing != null) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    if (footer != null) Text(footer!, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                    const Spacer(),
                    if (trailing != null)
                      Text('$trailing ›', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: titleColor ?? cs.primary)),
                  ]),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CountdownOverlay extends StatelessWidget {
  final int seconds;
  final VoidCallback onSkip;
  const _CountdownOverlay({required this.seconds, required this.onSkip});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Get in position', style: TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('$seconds', style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w800, height: 1.05)),
          const SizedBox(height: 10),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: onSkip,
            child: const Text('Skip'),
          ),
        ]),
      );
}

class _Pill extends StatelessWidget {
  final String text;
  final bool dark;
  const _Pill({required this.text, this.dark = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
            color: dark ? Colors.black.withValues(alpha: 0.6) : Colors.white, borderRadius: BorderRadius.circular(12)),
        child: Text(text,
            style: TextStyle(color: dark ? Colors.white : Colors.black, fontSize: 17, fontWeight: FontWeight.w700)),
      );
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.black.withValues(alpha: 0.45),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 54, height: 54, child: Icon(icon, color: Colors.white, size: 26)),
          ),
        ),
      );
}

class _Fade extends StatelessWidget {
  final bool top;
  const _Fade({required this.top});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [Colors.black.withValues(alpha: 0.55), Colors.transparent],
            ),
          ),
        ),
      );
}


/// Big, short-lived banner for a mid-rep cue ("Knees out!").
class _LiveCueBanner extends StatelessWidget {
  final String text;
  const _LiveCueBanner({required this.text});

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          decoration: BoxDecoration(color: dangerRed, borderRadius: BorderRadius.circular(16)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.bolt, color: Colors.white, size: 26),
            const SizedBox(width: 6),
            Text(text, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          ]),
        ),
      );
}

class _SmallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _SmallButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}

/// Rest between sets: the set coach's summary + a countdown.
class _RestSheet extends StatefulWidget {
  final int setIndex, reps;
  final Future<SetSummary> summary;
  const _RestSheet({required this.setIndex, required this.reps, required this.summary});

  @override
  State<_RestSheet> createState() => _RestSheetState();
}

class _RestSheetState extends State<_RestSheet> {
  SetSummary? _s;
  int _left = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.summary.then((s) {
      if (!mounted) return;
      setState(() {
        _s = s;
        _left = s.restSeconds;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _left = _left > 0 ? _left - 1 : 0);
        if (_left == 0) _timer?.cancel();
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final fc = context.fc;
    final s = _s;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Set ${widget.setIndex} done · ${widget.reps} reps',
              style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          if (s == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Text('Coach is reviewing your set…'),
              ]),
            )
          else ...[
            Row(children: [
              if (s.formScore != null) ...[
                Text('${s.formScore}', style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: cs.primary)),
                const SizedBox(width: 6),
                Text('form\nscore', style: t.bodySmall),
                const SizedBox(width: 16),
              ],
              Expanded(child: Text(s.headline, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 14),
            _line(Icons.check_circle, fc.success, 'Went well', s.wentWell),
            const SizedBox(height: 10),
            _line(Icons.flag, fc.danger, 'Next set', s.focus),
            const SizedBox(height: 18),
            Center(
              child: Text(_left > 0 ? 'Rest ${_left ~/ 60}:${(_left % 60).toString().padLeft(2, '0')}' : 'Ready when you are',
                  style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(s.source.startsWith('gemini') ? 'Set coach: Gemini' : 'Set coach: offline',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => Navigator.pop(context, 'next'),
            icon: const Icon(Icons.play_arrow),
            label: Text('Start set ${widget.setIndex + 1}'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => Navigator.pop(context, 'end'),
            icon: const Icon(Icons.stop),
            label: const Text('End workout'),
          ),
        ]),
      ),
    );
  }

  Widget _line(IconData icon, Color color, String label, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
              TextSpan(text: text),
            ])),
          ),
        ],
      );
}
