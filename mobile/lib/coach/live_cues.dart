// Mid-rep cues, computed on the phone with no network: while the user is in the bottom part of a rep, the
// joint-angle features from Model C are checked every frame, and a short cue ("Knees out!") is spoken the
// moment an error has persisted for a few frames. This complements Model B, which speaks a fuller cue
// after the rep. Thresholds are a bit stricter than the backend's SUPPORTS checks (coaching_kb.py), so the
// phone only interrupts for clear errors.
import '../vision/geometry.dart';

class LiveCue {
  final String error, cue;
  final double t;
  const LiveCue(this.error, this.cue, this.t);
  Map<String, dynamic> toJson() => {'error': error, 'cue': cue, 't_s': t};
}

class _Check {
  final String error, cue;
  final Set<String> blindViews; // views where this error can't be judged
  final bool Function(Map<String, double> f, Map<String, double> base) bad;
  _Check(this.error, this.cue, this.blindViews, this.bad);
}

bool _gt(double? v, double th) => v != null && !v.isNaN && v > th;
bool _lt(double? v, double th) => v != null && !v.isNaN && v < th;

bool _heelLifted(Map<String, double> f, Map<String, double> base) {
  final v = f['heel_lift'];
  if (v == null || v.isNaN) return false;
  final b = base['heel_lift'];
  if (b != null && !b.isNaN) {
    // Subtract standing flat-foot perspective offset (toes closer to camera project lower on screen).
    return v > 0.12 && (v - b) > 0.11;
  }
  return v > 0.22;
}

double? _max2(Map<String, double> f, String a, String b) {
  final v = [f[a], f[b]].whereType<double>().where((x) => !x.isNaN).toList();
  return v.isEmpty ? null : v.reduce((x, y) => x > y ? x : y);
}

final Map<String, List<_Check>> _checks = {
  'squat': [
    _Check('knee_valgus', 'Knees out!', {'side'}, (f, _) => _lt(f['knee_to_ankle_width'], 0.75)),
    _Check('forward_lean', 'Chest up!', {'front'}, (f, _) => _gt(f['trunk_lean_deg'], 50)),
    _Check('heel_lift', 'Heels down!', {'front'}, _heelLifted),
  ],
  'lunge': [
    _Check('knee_alignment', 'Front knee back!', {'front'}, (f, _) => _gt(f['knee_past_toe'], 0.25)),
    _Check('forward_lean', 'Stay tall!', {'front'}, (f, _) => _gt(f['trunk_lean_deg'], 45)),
  ],
  'push_up': [
    _Check('hip_sag', 'Hips up!', {'front'}, (f, _) => _gt(f['hip_sag'], 0.08)),
    _Check('elbow_flare', 'Tuck your elbows!', {'side'},
        (f, _) => _gt(_max2(f, 'shoulder_abduction_left', 'shoulder_abduction_right'), 80)),
  ],
};

/// One cue at most per rep, a cooldown between cues, and an error must persist for [framesNeeded]
/// consecutive frames (~0.5 s at 10-15 fps) deep enough in the rep so brief weight shifts can't trigger it.
class LiveCueEngine {
  final String exercise;
  final int framesNeeded;
  final double cooldownS;
  final Map<String, int> _streak = {};
  Map<String, double> _baseline = const {};
  bool _firedThisRep = false;
  double _lastAt = -100;

  LiveCueEngine(this.exercise, {this.framesNeeded = 6, this.cooldownS = 5});

  void startRep({Pose33? standingPose}) {
    _streak.clear();
    _firedThisRep = false;
    _baseline = standingPose == null ? const {} : frameFeatures(standingPose, exercise);
  }

  void reset() {
    _streak.clear();
    _baseline = const {};
    _firedThisRep = false;
  }

  /// Checks mid-rep features. If [primaryAngle] and [maxAngle] are supplied, waits until the
  /// primary joint has actually bent to or past [maxAngle] before accumulating streaks.
  LiveCue? update(Pose33 p, double t, {double? primaryAngle, double? maxAngle}) {
    final checks = _checks[exercise];
    if (checks == null || _firedThisRep || t - _lastAt < cooldownS) return null;
    if (primaryAngle != null && maxAngle != null && (primaryAngle.isNaN || primaryAngle > maxAngle)) {
      _streak.clear();
      return null;
    }
    final view = estimateView(p);
    final f = frameFeatures(p, exercise);
    for (final c in checks) {
      if (c.blindViews.contains(view)) {
        _streak[c.error] = 0;
        continue;
      }
      final n = c.bad(f, _baseline) ? (_streak[c.error] ?? 0) + 1 : 0;
      _streak[c.error] = n;
      if (n >= framesNeeded) {
        _firedThisRep = true;
        _lastAt = t;
        return LiveCue(c.error, c.cue, t);
      }
    }
    return null;
  }
}
