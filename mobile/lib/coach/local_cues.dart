// Offline fallback: a tiny version of the rule-based coach (backend/app/coaching_kb.py), used only
// when the backend can't be reached. Kept deliberately simple; the real coaching is Model B.
import 'coach_client.dart';

const _cues = {
  'squat__knee_valgus': 'Push your knees out over your toes.',
  'squat__forward_lean': 'Keep your chest up as you sit back.',
  'squat__insufficient_depth': 'Sit lower, hips to knee height.',
  'squat__heel_lift': 'Keep your heels down through the rep.',
  'lunge__knee_alignment': 'Keep your front knee above your ankle.',
  'lunge__forward_lean': 'Stay tall through your torso.',
  'lunge__insufficient_depth': 'Lower your back knee closer to the floor.',
  'push_up__hip_sag': "Squeeze your glutes so your hips don't drop.",
  'push_up__elbow_flare': 'Tuck your elbows to about 45 degrees.',
  'push_up__partial_rom': 'Lower your chest closer to the floor.',
};

CoachReply localReply(Map<String, dynamic> s, String source) {
  final q = s['pose_quality'] as Map<String, dynamic>;
  // Same rule as the backend: reposition only on low overall visibility (required_visible needs both sides,
  // which side views never pass).
  if ((q['visibility'] as num) < 0.6) {
    return CoachReply(
        action: 'reposition', cue: 'Adjust the camera so your whole body is visible.',
        explanation: 'Key joints were not clearly visible.', source: source);
  }
  final ma = s['model_a'] as Map<String, dynamic>;
  final err = ma['top_error'] as String;
  final p = (ma['top_prob'] as num).toDouble();
  if (p < 0.5) {
    return CoachReply(action: 'hold', cue: '', explanation: 'Not confident enough to correct.', source: source);
  }
  if (err == 'correct') {
    return CoachReply(action: 'praise', cue: 'Good rep.', explanation: 'Classified as correct form.', source: source);
  }
  final cue = _cues['${s['exercise']}__$err'] ?? 'Focus on your form.';
  return CoachReply(
      action: 'coach', error: err, severity: p > 0.7 ? 'medium' : 'low', cue: cue,
      explanation: 'Model A flagged ${err.replaceAll('_', ' ')} (${(p * 100).round()}%).', source: source);
}


/// Offline between-set summary (mirrors backend/app/set_coach.py rule_summary, simplified).
SetSummary localSetSummary(List<Map<String, dynamic>> reps, String source) {
  final judged = reps.where((r) => r['action'] == 'coach' || r['action'] == 'praise').toList();
  final errs = <String, int>{};
  for (final r in judged) {
    final e = r['error'] as String?;
    if (r['action'] == 'coach' && e != null && e != 'correct') errs[e] = (errs[e] ?? 0) + 1;
  }
  final clean = judged.length - errs.values.fold(0, (a, b) => a + b);
  final score = judged.isEmpty ? null : (100 * clean / judged.length).round();
  if (judged.isEmpty) {
    return SetSummary(
        headline: "${reps.length} reps done, but I couldn't see you well enough to judge them.",
        wentWell: 'You kept moving through the whole set.',
        focus: 'Set the phone so your whole body is in frame before the next set.',
        cue: 'Whole body in frame, then go.',
        restSeconds: 60,
        source: source);
  }
  if (errs.isEmpty) {
    return SetSummary(
        headline: 'Clean set: $clean of ${judged.length} reps looked good.',
        wentWell: 'Your form held up across the set.',
        focus: 'Keep the same tempo and control next set.',
        cue: 'Same control, same depth.',
        restSeconds: 60,
        formScore: score,
        source: source);
  }
  final top = errs.entries.reduce((a, b) => b.value > a.value ? b : a);
  final cue = _cues.entries.firstWhere((e) => e.key.endsWith('__${top.key}'),
      orElse: () => const MapEntry('', 'Slow and controlled.')).value;
  return SetSummary(
      headline: '$clean of ${judged.length} reps were clean; ${top.key.replaceAll('_', ' ')} showed up ${top.value} times.',
      wentWell: 'You finished all ${reps.length} reps.',
      focus: cue,
      cue: cue.split(' ').take(12).join(' '),
      restSeconds: 75,
      formScore: score,
      errorCounts: errs,
      source: source);
}
