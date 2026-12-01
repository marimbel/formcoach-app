// Orchestrates one workout session:
//   camera frame -> Model C pose (on device) -> One Euro smoothing -> visibility gate
//   -> rep counter (knee/elbow angle) -> snapshots of the 3 deepest frames
//   -> on rep end: Model A on the crops (on device) + joint-angle features
//   -> Model B coach via backend (Gemini) -> spoken cue / UI;  Model D on request (trainer screen).
//   During the rep: on-device mid-rep cues (live_cues.dart). Between sets: Gemini set coach (endSet()).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../models/app_config.dart';
import '../vision/form_classifier.dart';
import '../vision/frame_sampler.dart';
import '../vision/geometry.dart';
import '../vision/pose_service.dart';
import '../vision/rep_guard.dart';
import '../vision/temporal.dart';
import 'coach_client.dart';
import 'live_cues.dart';
import 'session_log.dart';

class _Snap {
  final double angle;
  final Crop crop;
  final Pose33 landmarks;
  _Snap(this.angle, this.crop, this.landmarks);
}

class SessionController extends ChangeNotifier {
  final LabelsConfig config;
  final ExerciseConfig ex;
  final FormClassifier? classifier;
  final String coachModel; // tuned | base | mock
  final bool preferFrontCamera;
  final CoachClient coach;
  final PoseService _pose = PoseService();
  final FlutterTts _tts = FlutterTts();
  final Stopwatch _clock = Stopwatch()..start();
  late final SessionLog log;

  List<CameraDescription> _cameras = [];
  int _camIndex = 0;
  CameraController? controller;
  bool _busy = false, _disposed = false;

  PoseSmoother _smoother = PoseSmoother();
  late final RepCounter counter;
  late final VisibilityGate gate;
  late final LiveCueEngine _live;
  late final RepGuard _guard;
  Timer? _countdownTimer;

  // UI state
  Pose33? landmarks;
  Size? uprightSize;
  bool needsReposition = false;
  bool isMoving = false;
  bool coachBusy = false;
  bool paused = false;
  bool audioEnabled;
  CoachReply? lastReply;
  String? cameraError;
  bool liveCuesEnabled;
  LiveCue? liveCue; // last mid-rep cue (shown briefly as a banner)
  int countdownRemaining = 0;
  final int initialCountdownSeconds;
  int setIndex = 1;
  int _setStartRep = 0, _setStartCount = 0;
  double _setStartT = 0;

  // per-rep state
  final List<_Snap> _snaps = [];
  Pose33? _lastUpLm;
  Pose33? _repStartLm;
  double _visSum = 0;
  int _visN = 0;
  final List<String> _history = [];
  int _repIndex = 0;
  double _lastSpokeAt = -100, _lastRepositionAt = -100, _lastFrameT = -1;
  int _praiseCount = 0;
  bool _lastWasError = false;

  SessionController({
    required this.config,
    required this.ex,
    required this.classifier,
    required this.coachModel,
    required String scenario,
    this.audioEnabled = true,
    this.liveCuesEnabled = true,
    this.preferFrontCamera = true,
    this.initialCountdownSeconds = 5,
    CoachClient? coachClient,
  }) : coach = coachClient ?? CoachClient() {
    counter = RepCounter(top: ex.top, bottomEnter: ex.bottomEnter, minRepSeconds: ex.minRepSeconds);
    gate = VisibilityGate(ex.requiredLandmarks, gateSeconds: math.max(config.gateSeconds, 1.8));
    _live = LiveCueEngine(ex.id);
    _guard = RepGuard(ex.id);
    log = SessionLog(
        sessionId: DateTime.now().millisecondsSinceEpoch.toString(),
        exercise: ex.id,
        coachModel: coachModel,
        scenario: scenario);
  }

  double get _now => _clock.elapsedMicroseconds / 1e6;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool get isFrontCamera => controller?.description.lensDirection == CameraLensDirection.front;
  bool get modelALoaded => classifier != null;
  bool get inCountdown => countdownRemaining > 0;
  int get reps => counter.count;
  int get setReps => counter.count - _setStartCount;
  bool get showLiveCue => liveCue != null && _now - liveCue!.t < 1.6;

  Future<void> start() async {
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.5);
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) throw CameraException('none', 'No camera found');
      final want = preferFrontCamera ? CameraLensDirection.front : CameraLensDirection.back;
      final i = _cameras.indexWhere((c) => c.lensDirection == want);
      _camIndex = i >= 0 ? i : 0;
      await _openCamera();
      if (!_disposed && initialCountdownSeconds > 0) {
        if (audioEnabled) _tts.speak('Get in position.');
        _beginCountdown(initialCountdownSeconds, onCompleteSpeak: 'Ready.');
      }
    } on CameraException catch (e) {
      cameraError = 'Camera unavailable: ${e.description ?? e.code}. Check camera permission in Settings.';
      _notify();
    }
  }

  void _beginCountdown(int seconds, {String? onCompleteSpeak}) {
    _countdownTimer?.cancel();
    countdownRemaining = seconds;
    needsReposition = false;
    isMoving = false;
    _resetTrackingState();
    _notify();
    if (seconds <= 0) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      if (paused) return;
      countdownRemaining--;
      if (countdownRemaining <= 0) {
        countdownRemaining = 0;
        timer.cancel();
        _resetTrackingState();
        if (audioEnabled && onCompleteSpeak != null && onCompleteSpeak.isNotEmpty) {
          _tts.speak(onCompleteSpeak);
        }
      }
      _notify();
    });
  }

  void skipCountdown() {
    if (!inCountdown) return;
    _countdownTimer?.cancel();
    countdownRemaining = 0;
    _resetTrackingState();
    _notify();
  }

  void _resetTrackingState() {
    gate.reset();
    _guard.reset();
    _live.reset();
    counter.cancelDown();
    _snaps.clear();
    _lastUpLm = null;
    _repStartLm = null;
  }

  Future<void> _openCamera() async {
    final c = CameraController(_cameras[_camIndex], ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888);
    await c.initialize();
    if (_disposed) {
      await c.dispose();
      return;
    }
    controller = c;
    await c.startImageStream(_onFrame);
    _notify();
  }

  Future<void> switchCamera() async {
    if (_cameras.length < 2) return;
    final old = controller;
    controller = null;
    _notify();
    await old?.stopImageStream();
    await old?.dispose();
    _camIndex = (_camIndex + 1) % _cameras.length;
    _smoother = PoseSmoother();
    await _openCamera();
  }

  /// Pause stops judging and speaking; the camera preview keeps running.
  void pause() {
    paused = true;
    _tts.stop();
    _notify();
  }

  void resume() {
    paused = false;
    _smoother = PoseSmoother(); // don't smooth across the gap
    _notify();
  }

  void setAudio(bool on) {
    audioEnabled = on;
    if (!on) _tts.stop();
    _notify();
  }

  Future<void> _onFrame(CameraImage image) async {
    if (_busy || _disposed || paused) return;
    _busy = true;
    try {
      final c = controller;
      if (c == null) return;
      final rot = _pose.rotationFor(c, c.description);
      if (rot == null) return;
      final t = _now;
      if (_lastFrameT > 0) log.frameIntervalsMs.add((t - _lastFrameT) * 1000);
      _lastFrameT = t;

      final sw = Stopwatch()..start();
      final pf = await _pose.detect(image, rot); // Model C
      log.poseMs.add(sw.elapsedMicroseconds / 1000);
      if (_disposed) return;

      final smoothed = pf == null ? null : _smoother(pf.landmarks, t);
      landmarks = smoothed;
      uprightSize = pf?.uprightSize ?? uprightSize;
      if (inCountdown) {
        needsReposition = false;
        isMoving = false;
        _notify();
        return; // let the user get into position while still showing the skeleton
      }

      needsReposition = gate.update(smoothed, t);
      if (needsReposition) {
        isMoving = false;
        counter.cancelDown();
        _live.reset();
        _snaps.clear();
        _repStartLm = null;
        _promptReposition(t);
        _notify();
        return; // don't count or judge reps we can't see
      }
      if (smoothed == null) {
        _notify();
        return;
      }

      isMoving = _guard.updateMoving(smoothed, t);
      final postureOk = _guard.inExercisePosture(smoothed);
      if (!postureOk || (isMoving && (!counter.inDown || _guard.cancelDownWhenMoving))) {
        counter.cancelDown();
        _live.reset();
        _snaps.clear();
        _repStartLm = null;
        _notify();
        return; // ignore walking toward/away from camera or wrong gross posture
      }

      final wasDown = counter.inDown;
      final angle = primaryAngle(smoothed, ex.angle, ex.combine);
      final ev = counter.update(angle, t);
      if (!wasDown && !ev.enteredDown) {
        _lastUpLm = smoothed;
      }
      if (ev.enteredDown) {
        _repStartLm = _lastUpLm ?? smoothed;
        _snaps.clear();
        _visSum = 0;
        _visN = 0;
        _live.startRep(standingPose: _repStartLm);
      }
      if (counter.inDown && liveCuesEnabled) {
        final cue = _live.update(smoothed, t, primaryAngle: angle, maxAngle: _guard.liveCueMaxAngle);
        if (cue != null) _speakLive(cue);
      }
      if (counter.inDown || ev.completed != null) {
        _visSum += gate.meanVisibility(smoothed);
        _visN++;
      }
      if (ev.newMin) _snapshot(image, rot, angle, smoothed);
      if (ev.completed != null) {
        final snaps = List<_Snap>.from(_snaps);
        final vis = _visN > 0 ? _visSum / _visN : 0.0;
        final bottomLm = snaps.isNotEmpty ? snaps.first.landmarks : smoothed;
        final valid = _guard.isValidCompletedRep(ev.completed!, startPose: _repStartLm, bottomPose: bottomLm);
        _repStartLm = null;
        if (!valid) {
          counter.undoLast();
          _snaps.clear();
        } else {
          final reqVisible = allVisible(bottomLm, ex.requiredLandmarks);
          unawaited(_handleRep(ev.completed!, snaps, vis, reqVisible, t));
        }
      }
      _notify();
    } catch (e, st) {
      debugPrint('frame error: $e\n$st');
    } finally {
      _busy = false;
    }
  }

  /// Keep the 3 deepest frames of the current rep (lowest angle first) as Model A inputs.
  void _snapshot(CameraImage image, int rot, double angle, Pose33 lm) {
    if (_snaps.length == 3 && angle >= _snaps.last.angle) return;
    final box = personBox(lm);
    final crop = sampleCrop(image, rot, box.left, box.top, box.side);
    _snaps.add(_Snap(angle, crop, lm));
    _snaps.sort((a, b) => a.angle.compareTo(b.angle));
    if (_snaps.length > 3) _snaps.removeLast();
  }

  Future<void> _handleRep(RepInfo info, List<_Snap> snaps, double vis, bool reqVisible, double tEnd) async {
    final idx = ++_repIndex;
    final sw = Stopwatch()..start();
    final indices = config.indicesFor(ex.id);
    Map<String, double> probs;
    if (classifier != null && snaps.isNotEmpty) {
      final all = <List<double>>[];
      for (final s in snaps) {
        all.add(await classifier!.predict(s.crop.input)); // Model A
      }
      probs = FormClassifier.maskedAverage(all, indices, config.classNames);
    } else {
      probs = {for (final e in ex.errors) e: 1.0 / ex.errors.length}; // no Model A: coach will hold
    }
    final modelAMs = sw.elapsedMicroseconds / 1000;
    final top = probs.entries.reduce((a, b) => b.value > a.value ? b : a);
    final lm = snaps.isNotEmpty ? snaps.first.landmarks : landmarks;
    if (lm == null) return;
    final feats = featuresForJson(frameFeatures(lm, ex.id)..['min_primary_angle'] = info.minAngle);
    final situation = <String, dynamic>{
      'exercise': ex.id,
      'rep_index': idx,
      'phase': 'bottom',
      'view': estimateView(lm),
      'pose_quality': {'visibility': vis.clamp(0.0, 1.0), 'required_visible': reqVisible},
      'model_a': {'top_error': top.key, 'top_prob': top.value, 'probs': probs},
      'pose_features': feats,
      'history': _history.length > 3 ? _history.sublist(_history.length - 3) : List<String>.from(_history),
    };
    if (reqVisible) _history.add(top.value >= 0.5 ? top.key : 'uncertain');

    coachBusy = true;
    _notify();
    final c0 = Stopwatch()..start();
    final jpeg = snaps.isNotEmpty ? encodeJpeg(snaps.first.crop.image) : null;
    final reply = await coach.coach(situation, jpeg: jpeg, model: coachModel, sessionId: log.sessionId);
    final coachMs = c0.elapsedMicroseconds / 1000;
    coachBusy = false;
    if (_disposed) return;
    lastReply = reply;
    _maybeSpeak(reply);
    log.reps.add(RepRecord(
        index: idx,
        tEnd: tEnd,
        situation: situation,
        reply: reply.toJson(),
        modelAMs: modelAMs,
        coachMs: coachMs,
        endToEndMs: (_now - tEnd) * 1000,
        modelALoaded: classifier != null));
    _notify();
  }

  void _speakLive(LiveCue cue) {
    liveCue = cue;
    log.liveCues.add(cue.toJson());
    if (audioEnabled) _tts.speak(cue.cue);
    HapticFeedback.lightImpact();
  }

  void _maybeSpeak(CoachReply r) {
    final now = _now;
    final wasError = _lastWasError;
    _lastWasError = r.action == 'coach';
    if (r.action == 'hold' || r.cue.isEmpty) return;
    // already said it mid-rep: don't repeat the same error right after, unless it's become serious
    final lc = liveCue;
    if (r.action == 'coach' && lc != null && lc.error == r.error && now - lc.t < 5 && r.severity != 'high') return;
    final cooldownOk = now - _lastSpokeAt >= config.speakCooldownSeconds;
    if (r.action == 'praise') {
      _praiseCount++;
      if (!(wasError || (cooldownOk && _praiseCount % 3 == 1))) return;
    } else if (!cooldownOk && r.severity != 'high') {
      return;
    }
    if (audioEnabled) _tts.speak(r.cue);
    _lastSpokeAt = now;
    if (r.action == 'coach') HapticFeedback.mediumImpact();
  }

  void _promptReposition(double t) {
    if (t - _lastRepositionAt < 6) return;
    _lastRepositionAt = t;
    log.repositionPrompts++;
    if (!audioEnabled) return;
    _tts.speak(ex.id == 'push_up'
        ? 'Move the phone so I can see you from head to heels.'
        : 'Step back so I can see your whole body.');
  }

  /// Ends the current set: pauses, waits briefly for the last rep's coach reply, then asks the between-set
  /// coach (Gemini over the whole set) for a summary, a focus for the next set and a rest time.
  Future<SetSummary> endSet() async {
    pause();
    for (var i = 0; i < 30 && coachBusy; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    final from = _setStartRep <= log.reps.length ? _setStartRep : log.reps.length;
    final reps = log.reps.sublist(from).map((r) {
      final reply = r.reply ?? const <String, dynamic>{};
      final ma = r.situation['model_a'] as Map<String, dynamic>?;
      return <String, dynamic>{
        'rep_index': r.index,
        'action': reply['action'] ?? 'hold',
        'error': reply['error'] ?? (reply['action'] == 'praise' ? 'correct' : null),
        'severity': reply['severity'],
        if (ma != null) 'top_prob': (ma['top_prob'] as num).toDouble(),
      };
    }).toList();
    final summary = await coach.setSummary(ex.id, setIndex, reps,
        durationS: _now - _setStartT, sessionId: log.sessionId);
    log.sets.add({'set': setIndex, 'reps': reps.length, ...summary.toJson()});
    if (audioEnabled && !_disposed) _tts.speak('${summary.headline} ${summary.focus}');
    return summary;
  }

  /// Starts the next set after the rest; speaks the focus cue from the set coach.
  void startNextSet(SetSummary? last) {
    setIndex++;
    _setStartRep = log.reps.length;
    _setStartCount = counter.count;
    _setStartT = _now;
    _history.clear();
    liveCue = null;
    lastReply = null;
    resume();
    if (audioEnabled && last != null && last.cue.isNotEmpty) _tts.speak(last.cue);
    if (initialCountdownSeconds > 0) {
      _beginCountdown(math.min(3, initialCountdownSeconds));
    }
  }

  Future<String> finish() async {
    _disposed = true;
    _countdownTimer?.cancel();
    final c = controller;
    controller = null;
    try {
      await c?.stopImageStream();
    } catch (_) {}
    await c?.dispose();
    await _tts.stop();
    await _pose.close();
    return log.save();
  }

  @override
  void dispose() {
    if (!_disposed) {
      _disposed = true;
      _countdownTimer?.cancel();
      controller?.dispose();
      _pose.close();
    }
    super.dispose();
  }
}
