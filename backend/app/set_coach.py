"""Between-set coach: after each set, Gemini looks at the whole set (every rep's decision) and gives a
short summary, one focus for the next set, a cue to speak when the next set starts, and a rest time.

Uses the base Gemini model in JSON mode (no fine-tuning: the task is summarising structured stats, which
the base model does well). Falls back to a rule-based summary so the app always gets an answer.
"""
from __future__ import annotations

import asyncio
import json
import time
from collections import Counter

from .prompting import MAX_CUE_WORDS
from .schemas import SetSummaryRequest, SetSummaryResponse
from .settings import Settings

NICE = {
    "knee_valgus": "knees caving in", "forward_lean": "leaning forward", "insufficient_depth": "not enough depth",
    "heel_lift": "heels lifting", "knee_alignment": "front knee drifting forward", "hip_sag": "hips sagging",
    "elbow_flare": "elbows flaring", "partial_rom": "partial range of motion",
}
FOCUS = {
    "knee_valgus": ("Drive your knees out over your toes on the way down.", "Knees out over your toes."),
    "forward_lean": ("Keep your chest up and sit your hips back.", "Chest up, sit back."),
    "insufficient_depth": ("Sit lower: aim for hips at knee height.", "Sit lower this set."),
    "heel_lift": ("Keep your whole foot planted, weight in your heels.", "Heels down the whole rep."),
    "knee_alignment": ("Keep your front knee stacked over your ankle.", "Front knee over your ankle."),
    "hip_sag": ("Squeeze your glutes and brace so your body stays in one line.", "Squeeze glutes, body straight."),
    "elbow_flare": ("Tuck your elbows to about 45 degrees from your body.", "Elbows tucked to forty-five."),
    "partial_rom": ("Lower your chest all the way toward the floor.", "Chest all the way down."),
}

SYSTEM = f"""You are FormCoach, a strength coach talking to the user during the rest between sets.
You get STATS for the set they just finished: the exercise, how many reps, how many were judged clean,
how often each form error was flagged, and the rep-by-rep sequence (so you can see if they improved or got
worse as they tired). Reply with ONE JSON object and nothing else:
{{"headline": <one short sentence summing up the set>,
 "went_well": <one sentence on what was good, specific to the stats>,
 "focus": <one sentence: the single most important thing to fix next set, and how>,
 "cue": <what the app says aloud as the next set starts: imperative, at most {MAX_CUE_WORDS} words>,
 "rest_seconds": <integer 30-180: longer if form broke down late in the set>}}
Rules: only mention errors that appear in the stats; use the real numbers; one focus only; encouraging,
plain language; never mention pain, injury or diagnosis. If no reps were judged, ask them to check the camera."""


def set_stats(req: SetSummaryRequest) -> dict:
    judged = [r for r in req.reps if r.action in ("coach", "praise")]
    errs = Counter(r.error for r in judged if r.action == "coach" and r.error and r.error != "correct")
    clean = sum(1 for r in judged if r.action == "praise" or (r.error in (None, "correct")))
    half = len(judged) // 2
    early = sum(1 for r in judged[:half] if r.action == "coach")
    late = sum(1 for r in judged[half:] if r.action == "coach")
    return {
        "exercise": req.exercise, "set_index": req.set_index, "reps": len(req.reps), "judged_reps": len(judged),
        "clean_reps": clean, "form_score": round(100 * clean / len(judged)) if judged else None,
        "error_counts": dict(errs), "errors_first_half": early, "errors_second_half": late,
        "not_judged": {"reposition": sum(r.action == "reposition" for r in req.reps),
                       "hold": sum(r.action == "hold" for r in req.reps)},
        "sequence": [r.error if r.action == "coach" else r.action for r in req.reps],
        "duration_s": round(req.duration_s) if req.duration_s else None,
    }


def rule_summary(st: dict, source: str, latency=None) -> SetSummaryResponse:
    n, j, clean, errs = st["reps"], st["judged_reps"], st["clean_reps"], st["error_counts"]
    base = dict(form_score=st["form_score"], error_counts=errs, source=source, model_latency_ms=latency)
    if j == 0:
        return SetSummaryResponse(
            headline=f"{n} reps done, but I couldn't see you well enough to judge them.",
            went_well="You kept moving through the whole set.",
            focus="Set the phone so your whole body is in frame before the next set.",
            cue="Whole body in frame, then go.", rest_seconds=60, **base)
    if not errs:
        return SetSummaryResponse(
            headline=f"Clean set: {clean} of {j} reps looked good.", went_well="Your form held up across the set.",
            focus="Keep the same tempo and control next set.", cue="Same control, same depth.",
            rest_seconds=60, **base)
    top, k = max(errs.items(), key=lambda kv: kv[1])
    focus, cue = FOCUS.get(top, ("Focus on clean, controlled reps.", "Slow and controlled."))
    tired = st["errors_second_half"] > st["errors_first_half"]
    return SetSummaryResponse(
        headline=f"{clean} of {j} reps were clean; {NICE.get(top, top)} showed up on {k}.",
        went_well=("Your first reps were solid." if tired else f"You finished all {n} reps."),
        focus=focus + (" It crept in as you tired, so slow down near the end." if tired else ""),
        cue=cue, rest_seconds=90 if tired else 60, **base)


class SetCoachService:
    def __init__(self, settings: Settings, client=None):
        self.s, self.client = settings, client

    async def _gemini(self, st: dict) -> str:
        from google.genai import types
        cfg = types.GenerateContentConfig(system_instruction=SYSTEM, temperature=0.4, max_output_tokens=400,
                                          response_mime_type="application/json")
        resp = await self.client.aio.models.generate_content(
            model=self.s.base_model, contents="STATS\n" + json.dumps(st, sort_keys=True), config=cfg)
        return resp.text or ""

    async def summarize(self, req: SetSummaryRequest) -> SetSummaryResponse:
        st = set_stats(req)
        if (req.model or "base") == "mock" or self.s.default_coach == "mock":
            return rule_summary(st, "rules")
        if self.client is None:
            return rule_summary(st, "fallback:not_configured")
        if st["judged_reps"] == 0:
            return rule_summary(st, "rules")
        t0 = time.perf_counter()
        try:
            text = await asyncio.wait_for(self._gemini(st), timeout=self.s.coach_timeout_s * 2)
        except asyncio.TimeoutError:
            return rule_summary(st, "fallback:timeout", (time.perf_counter() - t0) * 1000)
        except Exception as e:  # quota, auth, network
            return rule_summary(st, f"fallback:{type(e).__name__}", (time.perf_counter() - t0) * 1000)
        ms = (time.perf_counter() - t0) * 1000
        try:
            obj = json.loads(text.strip().removeprefix("```json").removesuffix("```").strip())
            fields = {k: str(obj[k]).strip() for k in ("headline", "went_well", "focus", "cue")}
            if not all(fields.values()):
                raise ValueError("empty field")
            fields["cue"] = " ".join(fields["cue"].split()[:MAX_CUE_WORDS])
            rest = int(max(30, min(180, int(obj.get("rest_seconds", 60)))))
        except Exception:
            return rule_summary(st, "fallback:invalid_output", ms)
        return SetSummaryResponse(**fields, rest_seconds=rest, form_score=st["form_score"],
                                  error_counts=st["error_counts"], source="gemini-base", model_latency_ms=ms)
