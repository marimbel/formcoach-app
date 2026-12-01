import 'package:flutter_test/flutter_test.dart';
import 'package:formcoach/coach/live_cues.dart';
import 'package:formcoach/vision/geometry.dart';
import 'package:formcoach/vision/rep_guard.dart';
import 'package:formcoach/vision/temporal.dart';

Pose33 _makePose({
  required double shoulderX,
  required double shoulderY,
  required double hipX,
  required double hipY,
  required double lKneeX,
  required double lKneeY,
  required double rKneeX,
  required double rKneeY,
  required double lAnkleX,
  required double lAnkleY,
  required double rAnkleX,
  required double rAnkleY,
  double wristYOffset = 0,
  double shoulderSpread = 40,
}) {
  final pts = List<Lm>.filled(33, const Lm(0, 0, 0.0));
  pts[lShoulder] = Lm(shoulderX - shoulderSpread / 2, shoulderY, 0.95);
  pts[rShoulder] = Lm(shoulderX + shoulderSpread / 2, shoulderY, 0.95);
  pts[lElbow] = Lm(shoulderX - shoulderSpread / 2, shoulderY + 40, 0.95);
  pts[rElbow] = Lm(shoulderX + shoulderSpread / 2, shoulderY + 40, 0.95);
  pts[lWrist] = Lm(shoulderX - shoulderSpread / 2, shoulderY + 80 + wristYOffset, 0.95);
  pts[rWrist] = Lm(shoulderX + shoulderSpread / 2, shoulderY + 80 + wristYOffset, 0.95);
  pts[lHip] = Lm(hipX - 15, hipY, 0.95);
  pts[rHip] = Lm(hipX + 15, hipY, 0.95);
  pts[lKnee] = Lm(lKneeX, lKneeY, 0.95);
  pts[rKnee] = Lm(rKneeX, rKneeY, 0.95);
  pts[lAnkle] = Lm(lAnkleX, lAnkleY, 0.95);
  pts[rAnkle] = Lm(rAnkleX, rAnkleY, 0.95);
  return pts;
}

Pose33 _standingPose({double cx = 200, double scale = 1.0}) {
  // Torso = 100 * scale, thigh = 100 * scale, shank = 100 * scale
  return _makePose(
    shoulderX: cx,
    shoulderY: 100,
    hipX: cx,
    hipY: 100 + 100 * scale,
    lKneeX: cx - 15 * scale,
    lKneeY: 100 + 200 * scale,
    rKneeX: cx + 15 * scale,
    rKneeY: 100 + 200 * scale,
    lAnkleX: cx - 15 * scale,
    lAnkleY: 100 + 300 * scale,
    rAnkleX: cx + 15 * scale,
    rAnkleY: 100 + 300 * scale,
    shoulderSpread: 40 * scale,
  );
}

void main() {
  test('RepGuard flags walking toward camera (ankles advance + shank grows)', () {
    final g = RepGuard('squat');
    expect(g.updateMoving(_standingPose(scale: 1.0), 0.0), isFalse);
    expect(g.updateMoving(_standingPose(scale: 1.12), 0.15), isFalse);
    expect(g.updateMoving(_standingPose(scale: 1.25), 0.30), isTrue);
    // Stays in settle cooldown briefly after stopping.
    expect(g.updateMoving(_standingPose(scale: 1.25), 0.55), isTrue);
    expect(g.updateMoving(_standingPose(scale: 1.25), 1.00), isFalse);
  });

  test('RepGuard flags walking sideways across frame', () {
    final g = RepGuard('squat');
    expect(g.updateMoving(_standingPose(cx: 200), 0.0), isFalse);
    expect(g.updateMoving(_standingPose(cx: 260), 0.30), isTrue);
  });

  test('RepGuard allows stationary squat even with strong forward torso lean and hip shift', () {
    final g = RepGuard('squat');
    final start = _standingPose();
    // Side/oblique squat bottom: torso foreshortens 30% and hips push back 55px, feet stay planted.
    final bottom = _makePose(
      shoulderX: 220,
      shoulderY: 210,
      hipX: 145,
      hipY: 260,
      lKneeX: 245,
      lKneeY: 300,
      rKneeX: 250,
      rKneeY: 300,
      lAnkleX: 185,
      lAnkleY: 400,
      rAnkleX: 215,
      rAnkleY: 400,
      shoulderSpread: 25,
    );
    expect(g.updateMoving(start, 0.0), isFalse);
    expect(g.updateMoving(bottom, 0.35), isFalse);
    const info = RepInfo(0.0, 0.7, 1.4, 105.0);
    expect(g.isValidCompletedRep(info, startPose: start, bottomPose: bottom), isTrue);
  });

  test('RepGuard rejects one-legged walking stride in front view as a squat', () {
    final g = RepGuard('squat');
    final start = _standingPose();
    // Front view (wide shoulders = 65 > 0.55 * 100), left knee straight (~175°), right knee bent (~110°).
    final stride = _makePose(
      shoulderX: 200,
      shoulderY: 100,
      hipX: 200,
      hipY: 200,
      lKneeX: 185,
      lKneeY: 300,
      rKneeX: 270,
      rKneeY: 270,
      lAnkleX: 185,
      lAnkleY: 400,
      rAnkleX: 215,
      rAnkleY: 365,
      shoulderSpread: 65,
    );
    const info = RepInfo(0.0, 0.5, 1.0, 130.0);
    expect(g.isValidCompletedRep(info, startPose: start, bottomPose: stride), isFalse);
  });

  test('RepGuard rejects standing upright posture for push-ups, accepts horizontal plank', () {
    final g = RepGuard('push_up');
    expect(g.inExercisePosture(_standingPose()), isFalse);
    // Horizontal plank (side view): shoulders at (150, 300), hips at (260, 310), ankles at (380, 330).
    final plank = _makePose(
      shoulderX: 150,
      shoulderY: 300,
      hipX: 260,
      hipY: 310,
      lKneeX: 320,
      lKneeY: 320,
      rKneeX: 320,
      rKneeY: 320,
      lAnkleX: 380,
      lAnkleY: 330,
      rAnkleX: 380,
      rAnkleY: 330,
      shoulderSpread: 15,
    );
    expect(g.inExercisePosture(plank), isTrue);
  });

  test('LiveCueEngine ignores shallow bends above maxAngle and fires after 6 deep frames', () {
    final engine = LiveCueEngine('squat');
    // Forward-leaning side view (> 50 deg trunk lean).
    final leaning = _makePose(
      shoulderX: 310,
      shoulderY: 160,
      hipX: 200,
      hipY: 230,
      lKneeX: 230,
      lKneeY: 310,
      rKneeX: 230,
      rKneeY: 310,
      lAnkleX: 200,
      lAnkleY: 400,
      rAnkleX: 200,
      rAnkleY: 400,
      shoulderSpread: 10,
    );
    // Angle 140 > maxAngle 125: must not fire even after many frames.
    for (var i = 0; i < 10; i++) {
      expect(engine.update(leaning, i * 0.1, primaryAngle: 140, maxAngle: 125), isNull);
    }
    // Deep enough (115 <= 125): fires on the 6th consecutive frame.
    for (var i = 0; i < 5; i++) {
      expect(engine.update(leaning, 2.0 + i * 0.1, primaryAngle: 115, maxAngle: 125), isNull);
    }
    final cue = engine.update(leaning, 2.5, primaryAngle: 115, maxAngle: 125);
    expect(cue, isNotNull);
    expect(cue!.error, 'forward_lean');
  });

  test('LiveCueEngine ignores flat-foot camera perspective for heel_lift and catches real lift', () {
    Pose33 obliquePose({required double heelY, required double footY}) {
      // Oblique view (sw / torso = 35 / 100 = 0.35), upright torso so forward_lean doesn't fire,
      // wide knee width so knee_valgus doesn't fire, shank length = 100.
      final p = _makePose(
        shoulderX: 200,
        shoulderY: 160,
        hipX: 200,
        hipY: 260,
        lKneeX: 175,
        lKneeY: 300,
        rKneeX: 225,
        rKneeY: 300,
        lAnkleX: 185,
        lAnkleY: 400,
        rAnkleX: 215,
        rAnkleY: 400,
        shoulderSpread: 35,
      );
      p[lHeel] = Lm(180, heelY, 0.95);
      p[rHeel] = Lm(210, heelY, 0.95);
      p[lFoot] = Lm(195, footY, 0.95);
      p[rFoot] = Lm(225, footY, 0.95);
      return p;
    }

    final standingFlat = obliquePose(heelY: 400, footY: 418); // raw heel_lift = 0.18 from perspective
    final squatFlat = obliquePose(heelY: 400, footY: 420); // stays flat (delta = 0.02)
    final squatHeelsUp = obliquePose(heelY: 384, footY: 418); // heel rises 16px (delta = 0.16)

    final engine = LiveCueEngine('squat');
    engine.startRep(standingPose: standingFlat);
    for (var i = 0; i < 8; i++) {
      expect(engine.update(squatFlat, 1.0 + i * 0.1, primaryAngle: 110, maxAngle: 125), isNull);
    }

    // Genuine heel lift fires on the 6th frame.
    LiveCue? fired;
    for (var i = 0; i < 6; i++) {
      fired = engine.update(squatHeelsUp, 2.0 + i * 0.1, primaryAngle: 110, maxAngle: 125);
    }
    expect(fired, isNotNull);
    expect(fired!.error, 'heel_lift');
  });

  test('VisibilityGate accepts side-view push-up when near side is clear and far side is occluded', () {
    const pushUpReq = [11, 12, 13, 14, 15, 16, 23, 24, 27, 28];
    final gate = VisibilityGate(pushUpReq, gateSeconds: 1.0);
    final pts = List<Lm>.filled(33, const Lm(0, 0, 0.0));
    // Left side (odd indices) clearly visible at 0.85, right side (even indices) occluded at 0.10.
    // Overall 2-sided mean is 0.475 (< 0.5), but left side mean is 0.85 (>= 0.5).
    for (final idx in pushUpReq) {
      pts[idx] = Lm(100, 100, idx.isOdd ? 0.85 : 0.10);
    }
    expect(gate.update(pts, 0.0), isFalse);
    expect(gate.update(pts, 2.0), isFalse);
  });

  test('LiveCueEngine does not fire Front knee back on a clean lunge whose back knee bends deeper', () {
    // Facing right: right leg is FRONT (hip flexed ~95°, knee stacked right over ankle/foot),
    // left leg is BACK (hip extended ~165°, knee bent tight ~60° ahead of back toes).
    final lunge = _makePose(
      shoulderX: 200,
      shoulderY: 160,
      hipX: 200,
      hipY: 260,
      lKneeX: 190,
      lKneeY: 360,
      rKneeX: 285,
      rKneeY: 295,
      lAnkleX: 115,
      lAnkleY: 345,
      rAnkleX: 285,
      rAnkleY: 400,
      shoulderSpread: 15,
    );
    lunge[lHeel] = const Lm(110, 345, 0.95);
    lunge[lFoot] = const Lm(115, 385, 0.95);
    lunge[rHeel] = const Lm(280, 400, 0.95);
    lunge[rFoot] = const Lm(315, 400, 0.95);

    final engine = LiveCueEngine('lunge');
    engine.startRep();
    for (var i = 0; i < 10; i++) {
      expect(engine.update(lunge, 1.0 + i * 0.1, primaryAngle: 75, maxAngle: 120), isNull);
    }
  });
}
