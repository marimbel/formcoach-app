// App-level motion, posture, and rep-validity guards.
// Keeps walking toward/away from the camera or standing upright during push-ups from
// triggering phantom reps or premature live cues, without blocking real stationary reps,
// stepping lunges, or floor push-ups, and without changing any AI models or parity geometry.
import 'dart:math' as math;

import 'geometry.dart';
import 'temporal.dart';

class _Anchor {
  final double t;
  final double scale; // shank length (squat/lunge) or torso length (push-up)
  final double? lAnkleX, lAnkleY;
  final double? rAnkleX, rAnkleY;
  final double? lWristX, lWristY;
  final double? rWristX, rWristY;
  final double? hipX;
  const _Anchor(
    this.t,
    this.scale,
    this.lAnkleX,
    this.lAnkleY,
    this.rAnkleX,
    this.rAnkleY,
    this.lWristX,
    this.lWristY,
    this.rWristX,
    this.rWristY,
    this.hipX,
  );
}

class RepGuard {
  final String exercise;
  final double windowSeconds;
  final double settleCooldownSeconds;
  final List<_Anchor> _history = [];
  double _movingUntil = -100;

  RepGuard(this.exercise, {this.windowSeconds = 0.50, this.settleCooldownSeconds = 0.45});

  void reset() {
    _history.clear();
    _movingUntil = -100;
  }

  /// Maximum primary joint angle at which mid-rep live cues are allowed to accumulate.
  /// Prevents cues from firing on tiny knee/elbow bends while shifting weight or starting to descend.
  double get liveCueMaxAngle => switch (exercise) {
        'squat' => 125.0,
        'lunge' => 120.0,
        'push_up' => 115.0,
        _ => 125.0,
      };

  /// Maximum acceptable bottom angle for a completed rep (still allows shallow / partial-ROM reps
  /// so insufficient_depth / partial_rom errors are caught).
  double get maxValidBottomAngle => switch (exercise) {
        'squat' => 142.0,
        'lunge' => 134.0,
        'push_up' => 120.0,
        _ => 142.0,
      };

  /// Whether [updateMoving] should abort an in-progress rep when the user moves.
  /// Lunges naturally step forward/back as part of the rep, so never cancel a lunge mid-rep.
  bool get cancelDownWhenMoving => exercise == 'squat';

  /// True when the user appears to be walking toward/away from or across the camera.
  bool updateMoving(Pose33 p, double t) {
    final anchor = _extractAnchor(p, t);
    if (anchor == null) return t < _movingUntil;

    _history.add(anchor);
    while (_history.length > 2 && t - _history.first.t > windowSeconds) {
      _history.removeAt(0);
    }

    var movingNow = false;
    final old = _history.first;
    final dt = t - old.t;
    if (dt >= 0.22 && old.scale > 1e-3 && anchor.scale > 1e-3) {
      if (exercise == 'push_up') {
        // In a push-up, hands (wrists) are planted on the floor and torso length is full-scale.
        // Only flag moving if hands slide substantially across the floor (repositioning / getting up).
        final wristMoves = _pairMoves(
          old.lWristX, old.lWristY, anchor.lWristX, anchor.lWristY,
          old.rWristX, old.rWristY, anchor.rWristX, anchor.rWristY,
          anchor.scale,
        );
        final minWristMove = wristMoves.isEmpty ? 0.0 : wristMoves.reduce(math.min);
        movingNow = minWristMove > 0.55;
      } else {
        // Compare the SAME ankle across frames so far-leg visibility flicker can't fake motion.
        final ankleMoves = _pairMoves(
          old.lAnkleX, old.lAnkleY, anchor.lAnkleX, anchor.lAnkleY,
          old.rAnkleX, old.rAnkleY, anchor.rAnkleX, anchor.rAnkleY,
          anchor.scale,
        );
        final scaleChange = (anchor.scale - old.scale).abs() / old.scale;
        final hipDx = (anchor.hipX != null && old.hipX != null)
            ? (anchor.hipX! - old.hipX!).abs() / anchor.scale
            : 0.0;

        if (exercise == 'lunge') {
          // A lunge steps one foot while the other stays planted. Walking moves BOTH feet together
          // or rapidly approaches/retreats from the camera.
          final bothFeetMoved = ankleMoves.length == 2 && ankleMoves.reduce(math.min) > 0.45;
          movingNow = bothFeetMoved || (scaleChange > 0.35 && hipDx > 0.60);
        } else {
          // Squats keep feet planted on the floor.
          final maxAnkleMove = ankleMoves.isEmpty ? 0.0 : ankleMoves.reduce(math.max);
          final minAnkleMove = ankleMoves.isEmpty ? 0.0 : ankleMoves.reduce(math.min);
          movingNow = maxAnkleMove > 0.45 ||
              (ankleMoves.length == 2 && minAnkleMove > 0.30) ||
              (scaleChange > 0.25 && maxAnkleMove > 0.20) ||
              (hipDx > 0.85 && maxAnkleMove > 0.25);
        }
      }
    }

    if (movingNow) {
      _movingUntil = t + settleCooldownSeconds;
    }
    return movingNow || t < _movingUntil;
  }

  /// Checks whether the body is roughly in the right gross orientation for [exercise].
  /// Stops walking/standing upright from counting as push-ups, while accepting side and oblique planks.
  bool inExercisePosture(Pose33 p) {
    final lean = _torsoLeanFromVertical(p);
    if (exercise == 'push_up') {
      if (lean != null && lean >= 30.0) return true;
      // Fallback for front-oblique push-up where 2D torso appears foreshortened:
      // hands (wrists) are near/below hip or knee level rather than hanging beside standing hips.
      final wristY = _meanVisibleY(p, lWrist, rWrist);
      final hipY = _meanVisibleY(p, lHip, rHip);
      final kneeY = _meanVisibleY(p, lKnee, rKnee);
      final scale = _torsoLength(p) ?? _shankLength(p);
      if (wristY != null && kneeY != null && scale != null && wristY >= kneeY - 0.30 * scale) {
        return true;
      }
      if (wristY != null && hipY != null && scale != null && wristY >= hipY + 0.15 * scale) {
        return true;
      }
      return false;
    }
    // Squat / lunge: upright-ish (not lying flat on the floor).
    if (lean != null && lean > 85.0) return false;
    return true;
  }

  /// Final sanity check when [RepCounter] reports a completed rep.
  /// Kept forgiving so real squats/lunges/push-ups in oblique or side views always count.
  bool isValidCompletedRep(RepInfo info, {Pose33? startPose, Pose33? bottomPose}) {
    final duration = info.endT - info.startT;
    if (duration < 0.45 || duration > 15.0) return false;
    if (info.minAngle.isNaN || info.minAngle > maxValidBottomAngle) return false;
    if (bottomPose == null) return true;

    if (exercise == 'push_up') {
      return inExercisePosture(bottomPose);
    }

    // In front view only (where both knees share the same camera perspective),
    // reject a one-legged walking stride (one knee straight > 160°, other deeply bent < 130°).
    if (exercise == 'squat' && estimateView(bottomPose) == 'front') {
      final lv = math.min(math.min(bottomPose[lHip].v, bottomPose[lKnee].v), bottomPose[lAnkle].v);
      final rv = math.min(math.min(bottomPose[rHip].v, bottomPose[rKnee].v), bottomPose[rAnkle].v);
      if (lv >= visThresh && rv >= visThresh) {
        final kl = jointAngle(bottomPose, lHip, lKnee, lAnkle);
        final kr = jointAngle(bottomPose, rHip, rKnee, rAnkle);
        if (!kl.isNaN && !kr.isNaN) {
          final maxK = math.max(kl, kr), minK = math.min(kl, kr);
          if (maxK > 160.0 && minK < 130.0) return false;
        }
      }
    }

    return true;
  }

  static List<double> _pairMoves(
    double? oldLX,
    double? oldLY,
    double? curLX,
    double? curLY,
    double? oldRX,
    double? oldRY,
    double? curRX,
    double? curRY,
    double scale,
  ) {
    final moves = <double>[];
    if (curLX != null && curLY != null && oldLX != null && oldLY != null) {
      final dx = curLX - oldLX, dy = curLY - oldLY;
      moves.add(math.sqrt(dx * dx + dy * dy) / scale);
    }
    if (curRX != null && curRY != null && oldRX != null && oldRY != null) {
      final dx = curRX - oldRX, dy = curRY - oldRY;
      moves.add(math.sqrt(dx * dx + dy * dy) / scale);
    }
    return moves;
  }

  _Anchor? _extractAnchor(Pose33 p, double t) {
    final scale = exercise == 'push_up' ? (_torsoLength(p) ?? _shankLength(p)) : (_shankLength(p) ?? _torsoLength(p));
    if (scale == null) return null;
    final lA = p[lAnkle].v >= visThresh, rA = p[rAnkle].v >= visThresh;
    final lW = p[lWrist].v >= visThresh, rW = p[rWrist].v >= visThresh;
    return _Anchor(
      t,
      scale,
      lA ? p[lAnkle].x : null,
      lA ? p[lAnkle].y : null,
      rA ? p[rAnkle].x : null,
      rA ? p[rAnkle].y : null,
      lW ? p[lWrist].x : null,
      lW ? p[lWrist].y : null,
      rW ? p[rWrist].x : null,
      rW ? p[rWrist].y : null,
      _meanVisibleX(p, lHip, rHip),
    );
  }

  static double? _torsoLength(Pose33 p) {
    final vals = <double>[];
    if (p[lShoulder].v >= visThresh && p[lHip].v >= visThresh) {
      vals.add(math.sqrt(math.pow(p[lShoulder].x - p[lHip].x, 2) + math.pow(p[lShoulder].y - p[lHip].y, 2)));
    }
    if (p[rShoulder].v >= visThresh && p[rHip].v >= visThresh) {
      vals.add(math.sqrt(math.pow(p[rShoulder].x - p[rHip].x, 2) + math.pow(p[rShoulder].y - p[rHip].y, 2)));
    }
    if (vals.isEmpty) return null;
    final mean = vals.reduce((a, b) => a + b) / vals.length;
    return mean > 1e-3 ? mean : null;
  }

  static double? _shankLength(Pose33 p) {
    final vals = <double>[];
    if (p[lKnee].v >= visThresh && p[lAnkle].v >= visThresh) {
      vals.add(math.sqrt(math.pow(p[lKnee].x - p[lAnkle].x, 2) + math.pow(p[lKnee].y - p[lAnkle].y, 2)));
    }
    if (p[rKnee].v >= visThresh && p[rAnkle].v >= visThresh) {
      vals.add(math.sqrt(math.pow(p[rKnee].x - p[rAnkle].x, 2) + math.pow(p[rKnee].y - p[rAnkle].y, 2)));
    }
    if (vals.isEmpty) return null;
    final mean = vals.reduce((a, b) => a + b) / vals.length;
    return mean > 1e-3 ? mean : null;
  }

  static double? _torsoLeanFromVertical(Pose33 p) {
    final sx = _meanVisibleX(p, lShoulder, rShoulder);
    final sy = _meanVisibleY(p, lShoulder, rShoulder);
    final hx = _meanVisibleX(p, lHip, rHip);
    final hy = _meanVisibleY(p, lHip, rHip);
    if (sx == null || sy == null || hx == null || hy == null) return null;
    final ux = sx - hx, uy = sy - hy;
    if (ux * ux + uy * uy < 1e-6) return null;
    final a = angleDeg(hx, hy - 1.0, hx, hy, hx + ux, hy + uy);
    return a.isNaN ? null : a;
  }

  static double? _meanVisibleX(Pose33 p, int a, int b) {
    final aOk = p[a].v >= visThresh, bOk = p[b].v >= visThresh;
    if (aOk && bOk) return (p[a].x + p[b].x) / 2;
    if (aOk) return p[a].x;
    if (bOk) return p[b].x;
    return null;
  }

  static double? _meanVisibleY(Pose33 p, int a, int b) {
    final aOk = p[a].v >= visThresh, bOk = p[b].v >= visThresh;
    if (aOk && bOk) return (p[a].y + p[b].y) / 2;
    if (aOk) return p[a].y;
    if (bOk) return p[b].y;
    return null;
  }
}
