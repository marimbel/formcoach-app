# FormCoach demo video: full script (≈ 5½ minutes)

**Assignment rules:**
- Show the **actual mobile app using camera input**, on **previously unseen real-world examples**: people and a room that are in no training data.
- Narrate it, and upload it to YouTube.
- Don't show Colab notebooks or code.

**Before you record:**
- Use a physical Android phone on a tripod, or a stack of books, at hip height, 2–3 m away. Build the app with the backend URL and API key so Gemini coaching is live.
- Record the phone screen with Android's screen recorder. Film the person with a second phone.
- When editing, put the phone screen big and the person in a corner (picture-in-picture), or show them side by side.
- Use a friend or family member who isn't in any dataset, with their consent, and a room you haven't used.
- Turn the phone volume up so the spoken cues come through on the recording.
- Record the narration afterwards over the edited video. It's easier than talking while exercising.

Lines marked **NARRATOR** are read out. Lines in *[brackets]* are what's on screen.

---

### 1. Intro (0:00–0:25)
*[Title card: "FormCoach: a real-time AI fitness coach", CS 663 Project 2, Group 1, names. Then the app's Home screen.]*

**NARRATOR:** "This is FormCoach, an AI fitness coach that runs on an Android phone. You prop the phone up, pick an exercise, and it watches your form through the camera and coaches you out loud while you work out. Everything in this video is new footage: the person and the room were never part of our training data."

### 2. Setup and pose (0:25–0:50)
*[Tap Squat, then the "Set up for Squat" sheet, then "I'm ready". The camera opens and the green skeleton snaps onto the person.]*

**NARRATOR:** "We choose squats. The app shows how to place the phone. As soon as the camera starts, a pretrained pose model, Google's BlazePose, finds 33 points on the body in every frame, right on the phone. That skeleton is how the app counts reps and measures joint angles."

### 3. Reposition prompt (0:50–1:05)
*[The person steps too close, or half out of frame. The blue "I can't see you clearly" banner appears and the voice says "Step back so I can see your whole body." They step back and it clears.]*

**NARRATOR:** "If it can't see the body well enough, it says so and waits, instead of guessing."

### 4. Good reps (1:05–1:35)
*[4 clean squats. The rep counter goes up, green "Good rep!" cards appear, and you hear the praise cue.]*

**NARRATOR:** "Here are some good squats. At the bottom of every rep, the phone crops the body and runs our first model, a MobileNetV3 we fine-tuned on squat, lunge and push-up form. That result, together with the joint angles, goes to our second model, a Gemini 3.5 Flash we fine-tuned on Google Cloud. Gemini decides whether to praise, correct, wait, or ask for a better camera angle, and writes one short cue that the phone speaks."

### 5. Error: mid-rep cue plus Gemini cue (1:35–2:15)
*[The person lets their knees cave in. During the rep, the red banner "Knees out!" flashes and the voice says it. After the rep, the red cue card shows "Knees caving in", with Gemini's cue spoken.]*

**NARRATOR:** "Now the knees cave in. Notice two things. First, the phone says 'knees out' while they're still in the rep. That check runs on the phone and needs no internet. Then, right after the rep, the fine-tuned Gemini coach gives a fuller correction based on what it measured."

### 6. Visual Trainer (2:15–2:35)
*[Tap the red card's "See correct form". The Visual Trainer screen shows the generated illustration and key points.]*

**NARRATOR:** "Tapping the cue shows what correct form looks like. This illustration is made by a third model, Gemini's image generator, for this specific error."

### 7. Between sets (2:35–3:15)
*[Back to live, then tap "End set". The rest sheet shows "Coach is reviewing your set…", then the form score, headline, went well, next set focus and the rest countdown, and the voice reads it. Tap "Start set 2"; the voice says the focus cue.]*

**NARRATOR:** "When the set is done, we tap End set. Gemini looks at the whole set, rep by rep, and gives a form score, what went well, the one thing to focus on next, and a rest time. When the next set starts, it reminds you of that focus."

### 8. Push-ups (3:15–3:55)
*[Phone on the floor, about 45° from the person's side. A few good push-ups ("Good rep!"), then hips sagging, with the "Hips up!" banner and Gemini's cue.]*

**NARRATOR:** "The same pipeline works for push-ups. With the phone on the floor, it counts reps from the elbow angle, and here it catches the hips sagging, first with an instant cue and then with Gemini's correction."

### 9. Lunges (3:55–4:15)
*[A few lunges filmed from the side; the rep counter goes up.]*

**NARRATOR:** "And lunges. We didn't have labeled lunge mistakes in time to train on, so for lunges the app counts reps and coaches on what it can measure. That's one of the limitations in our report."

### 10. Base vs fine-tuned (4:15–4:55)
*[Settings, Testing, Coach model: switch to Base. Do one rep where the person is half hidden, or a borderline rep. The base coach gives a confident correction or praise anyway. Switch back to Tuned and repeat: the tuned coach holds or asks to reposition.]*

**NARRATOR:** "To compare, the app can switch to the original, un-tuned Gemini. The base model tends to coach even when the evidence is weak. The fine-tuned model learned when to hold back or ask for a better angle. On 60 held-out test situations, the fine-tuned model chose the right action 93% of the time, compared with 78% for the base model, and it got every low-visibility case right."

### 11. An honest failure (4:55–5:15)
*[Dim the lights, or have the person wear baggy clothes. Show the skeleton jittering, or a missed or wrong cue.]*

**NARRATOR:** "It isn't perfect. In dim light, or with very baggy clothes, the pose points jitter and it can miss an error or flag the wrong one. Our first model is also much stronger on squats than on push-ups, because most of the public training data was squats."

### 12. Wrap-up (5:15–5:35)
*[End the workout, then the Session Summary with the score ring, then the Progress tab with the chart.]*

**NARRATOR:** "At the end you get a summary of the session and your progress over time. That's FormCoach: pose estimation, a fine-tuned image classifier and a fine-tuned Gemini coach working together, live on a phone. Thanks for watching."

---

**After recording:**
1. Add on-screen captions for the spoken cues, so the video still makes sense without sound.
2. Upload to YouTube as **Unlisted**, or Public if your instructor requires it.
3. Paste the link into the README, where it says *(YouTube link)*, and into Section 14 of the report. Or send it to Claude to update both.
