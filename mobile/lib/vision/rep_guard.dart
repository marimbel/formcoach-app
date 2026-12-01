// App-level motion, posture, and rep-validity guards.
// Keeps walking toward/away from the camera or standing upright during push-ups from
// triggering phantom reps or premature live cues, without blocking real stationary reps
// or changing any AI models / Python-parity geometry formulas.
import 'dart:math' as math;

import 'geometry.dart';
import 'temporal.dart';

class _Anchor {
  final double t;
  final double shank; // knee-to-ankle length in pixels (stable during squats, unlike torso lean)
  final double? lAnkleX, lAnkleY;
  final double? rAnkleX, rAnkleY;
  final double? hipX;
  const _Anchor(this.t, this.shank, this.lAnkleX, this.lAnkleY, this.rAnkleX, this.rAnkleY, this.hipX);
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
        'push_up' => 110.0,
        _ => 125.0,
      };

  /// Maximum acceptable bottom angle for a completed rep (still allows shallow / partial-ROM reps
  /// so insufficient_depth / partial_rom errors are caught).
  double get maxValidBottomAngle => switch (exercise) {
        'squat' => 142.0,
        'lunge' => 132.0,
        'push_up' => 115.0,
        _ => 142.0,
      };

  /// True when the user appears to be walking toward/away from or across the camera.
  /// Uses per-ankle floor anchoring and shank scale rather than torso length or hip X,
  /// so forward torso lean and hips sitting back during a real squat never trigger it.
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
    if (dt >= 0.22 && old.shank > 1e-3 && anchor.shank > 1e-3) {
      // Compare the SAME ankle across frames so far-leg visibility flicker can't fake motion.
      final ankleMoves = <double>[];
      if (anchor.lAnkleX != null && anchor.lAnkleY != null && old.lAnkleX != null && old.lAnkleY != null) {
        final dx = anchor.lAnkleX! - old.lAnkleX!;
        final dy = anchor.lAnkleY! - old.lAnkleY!;
        ankleMoves.add(math.sqrt(dx * dx + dy * dy) / anchor.shank);
      }
      if (anchor.rAnkleX != null && anchor.rAnkleY != null && old.rAnkleX != null && old.rAnkleY != null) {
        final dx = anchor.rAnkleX! - old.rAnkleX!;
        final dy = anchor.rAnkleY! - old.rAnkleY!;
        ankleMoves.add(math.sqrt(dx * dx + dy * dy) / anchor.shank);
      }

      // Walking rapidly toward/away from the lens grows/shrinks shank length too.
      final shankScaleChange = (anchor.shank - old.shank).abs() / old.shank;
      final hipDx = (anchor.hipX != null && old.hipX != null)
          ? (anchor.hipX! - old.hipX!).abs() / anchor.shank
          : 0.0;

      if (exercise == 'lunge') {
        // In a lunge one foot steps while the back foot stays planted; walking moves both feet / translates body.
        final bothFeetMoved = ankleMoves.length == 2 && ankleMoves.reduce(math.min) > 0.35;
        movingNow = bothFeetMoved || shankScaleChange > 0.28 || hipDx > 0.90;
      } else {
        // Squats and push-ups keep feet planted on the floor.
        final maxAnkleMove = ankleMoves.isEmpty ? 0.0 : ankleMoves.reduce(math.max);
        final minAnkleMove = ankleMoves.isEmpty ? 0.0 : ankleMoves.reduce(math.min);
        // Require either a clear stride (ankle travel > 0.42 shanks), both feet translating together,
        // or a large approach/retreat scale jump + foot shift.
        movingNow = maxAnkleMove > 0.45 ||
            (ankleMoves.length == 2 && minAnkleMove > 0.30) ||
            (shankScaleChange > 0.25 && maxAnkleMove > 0.20) ||
            (hipDx > 0.85 && maxAnkleMove > 0.25);
      }
    }

    if (movingNow) {
      _movingUntil = t + settleCooldownSeconds;
    }
    return movingNow || t < _movingUntil;
  }

  /// Checks whether the body is roughly in the right gross orientation for [exercise].
  /// Mainly stops walking/standing upright from counting as push-ups.
  bool inExercisePosture(Pose33 p) {
    final lean = _torsoLeanFromVertical(p);
    if (exercise == 'push_up') {
      if (lean != null && lean >= 35.0) return true;
      // Fallback for straight-on front-oblique push-up where 2D torso appears foreshortened:
      // hands (wrists) are down near/below knee level rather than up by the chest/hips.
      final wristY = _meanVisibleY(p, lWrist, rWrist);
      final kneeY = _meanVisibleY(p, lKnee, rKnee);
      final scale = _shankLength(p);
      if (wristY != null && kneeY != null && scale != null && wristY >= kneeY - 0.20 * scale) {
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

  static _Anchor? _extractAnchor(Pose33 p, double t) {
    final shank = _shankLength(p);
    if (shank == null) return null;
    final lOk = p[lAnkle].v >= visThresh;
    final rOk = p[rAnkle].v >= visThresh;
    return _Anchor(
      t,
      shank,
      lOk ? p[lAnkle].x : null,
      lOk ? p[lAnkle].y : null,
      rOk ? p[rAnkle].x : null,
      rOk ? p[rAnkle].y : null,
      _meanVisibleX(p, lHip, rHip),
    );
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
