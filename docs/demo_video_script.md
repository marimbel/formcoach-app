# Demo video: shot list and narration (≈ 5–6 minutes)

Rules from the assignment: show the **actual mobile app using camera input**, on **previously unseen real-world
examples** (people and rooms that are in no training data), **narrated**, uploaded to YouTube. Don't show
Colab notebooks or code.

**Setup:** a physical Android phone if you have one (the emulator's webcam works too, but a phone on a tripod
looks better). Build with `--dart-define=BACKEND_URL=... --dart-define=API_KEY=...` so Gemini coaching is live.
Record the phone screen with Android's built-in screen recorder, and film the person with a second phone so the
viewer sees both (picture-in-picture when editing). Use a new room and at least one person who isn't in any
dataset, for example a friend or family member, with their consent.

| # | Time | Show | Say (narration) |
|---|---|---|---|
| 1 | 0:00–0:20 | Title card, then the home screen | "This is FormCoach, an AI fitness coach that watches your form through the phone camera and coaches you out loud in real time. Everything you'll see is new footage of people and a room the models never saw in training." |
| 2 | 0:20–0:45 | Pick Squat, prop the phone up, the skeleton appears | "On the phone, a pretrained pose model finds 33 body points every frame. It counts reps and tells us where the body is." |
| 3 | 0:45–1:00 | Stand too close or step out of frame, so the "I can't see you" banner shows | "If it can't see your whole body, it asks you to move instead of guessing." |
| 4 | 1:00–1:40 | 3–4 good squats; "Good rep!" cards and voice | "After each rep, our fine-tuned MobileNet model classifies the form from the camera image, and our fine-tuned Gemini model turns that into one short spoken cue." |
| 5 | 1:40–2:20 | Squats with knees caving in; the red mid-rep banner "Knees out!", then the after-rep cue | "Here the knees cave in. The phone says 'Knees out' during the rep, with no internet needed, and after the rep Gemini explains what it measured." |
| 6 | 2:20–2:40 | Tap the cue card, so the Visual Trainer image appears | "Tapping the cue shows what correct form looks like, drawn by a Gemini image model." |
| 7 | 2:40–3:20 | Tap End set; the rest sheet shows the form score, focus and countdown, and the voice reads it | "Between sets, Gemini reviews the whole set, picks one thing to focus on and sets a rest time. When the next set starts, it reminds you of the focus." |
| 8 | 3:20–4:00 | Push-ups (phone on the floor, diagonal view): good reps, then hips sagging, so "Hips up!" | "The same pipeline works for push-ups: here it catches the hips sagging." |
| 9 | 4:00–4:30 | Lunges: good reps, rep count | "And lunges. We didn't have labeled lunge errors in time, so for lunges it counts reps and coaches only on what it can measure." |
| 10 | 4:30–5:10 | Settings: coach set to Base, do a rep with a bad angle or a half-visible body; then switch to Tuned and repeat | "To compare, we can switch to base Gemini. The base model coaches even when the evidence is weak; the fine-tuned model learned to hold back or ask for a better angle. On our held-out test it chose the right action 93% of the time versus 78% for the base model." |
| 11 | 5:10–5:30 | A failure: dim light or baggy clothes, where a cue is wrong or missing | "It isn't perfect. In dim light the pose points jitter and it can miss an error, which is one of the limitations in our report." |
| 12 | 5:30–5:45 | Session summary and progress chart | "At the end you get a summary and your progress over time. Thanks for watching." |

**Tips:**
- Keep each segment short, and cut the waiting.
- Turn the phone volume up so the spoken cues are audible on the recording.
- Add captions for the cues, so the video still makes sense without sound.
- Upload as Unlisted (or Public, if the course requires it), then add the link to the README and to Section 14 of the report.
