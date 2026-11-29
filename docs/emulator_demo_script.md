# FormCoach live demo on the Android emulator: script (≈ 6–7 minutes)

Two roles:
- **Presenter:** drives the laptop and talks.
- **Mover:** does the exercises in front of the laptop webcam.

If you demo alone, you do both: start a set, step back, exercise, then come back to the laptop.

---

## Setup (do this before the demo, not live)

1. **Point the emulator at the laptop webcam.** In Android Studio, go to **Device Manager**, click the ✏️ (Edit) next to your Pixel 8 device, then **Show Advanced Settings** (or **Additional settings**), then **Camera**. Set **Front: Webcam0**, and **Back: Webcam0** or VirtualScene, then **Finish**. Cold-boot the emulator: **⋮ → Cold Boot Now**. In the app's Settings, set **Camera View: Front**.
2. **Make sure the latest app is on the emulator:** `git pull`, then `flutter pub get`, then **Run ▶**. Run args must include `--dart-define=BACKEND_URL=https://…run.app --dart-define=API_KEY=…`. Check that the "Model A not loaded" banner does **not** appear.
3. **Warm up the backend.** Do one squat session about 2 minutes before you present, so the first Gemini reply isn't slow (Cloud Run cold start).
4. **Room setup:**
   - Put the laptop at hip height (a chair on a table works), with the webcam facing an empty wall.
   - The mover stands **2–3 m away**, turned about 45°, with their whole body in frame.
   - Use bright, even light from the front, not a window behind the mover.
   - For push-ups, put the laptop on the floor, 2 m away, turned about 45° from the mover's side.
5. **Sound:** laptop volume up, so the room hears the spoken cues. Turn off notifications.
6. **Have a backup ready:** a 1-minute screen recording of a good run. If the Wi-Fi or backend fails live, you can play it, or just continue: the app falls back to offline cues and says "Coach: offline".

---

## Script

### 0. Opening (0:00–0:30)
*[Emulator on the Home screen, mirrored on the projector.]*

**Presenter:** "This is FormCoach, our AI fitness coach. It's running here on an Android emulator, using this laptop's webcam as the phone camera. Our mover hasn't been in any of our training data, and neither has this room, so everything you see is an unseen, real-world example."

### 1. Choose an exercise (0:30–0:50)
*[Tap **Squat**. The "Set up for Squat" sheet appears.]*

**Presenter:** "We pick squats. The app tells you how to place the camera: hip height, two to three metres away, turned about 45 degrees. That angle lets it see both depth and knee position."

*[Tap **I'm ready**. The camera view opens.]*

### 2. Pose tracking and the visibility check (0:50–1:20)
*[The mover walks in close to the laptop, so the body is cut off. The blue "I can't see you clearly" banner appears and the voice says "Step back so I can see your whole body." The mover steps back to the mark. The green skeleton appears and the banner clears.]*

**Presenter:** "The first model, Google's BlazePose, finds 33 body points in every frame, right on the device. You can see the skeleton. If it can't see enough of the body, it tells you to move instead of guessing at your form."

### 3. Good reps (1:20–1:50)
*[The mover does 3–4 slow, clean squats. The rep counter goes up, green "Good rep!" cards appear, and you hear "Nice rep" or similar.]*

**Presenter:** "Each time a rep finishes, the app crops the body at the bottom of the rep and runs our fine-tuned MobileNetV3 classifier on the device. That classifier and the joint angles go to our fine-tuned Gemini model in the cloud, which decides what to say. Good reps get a short bit of praise. It doesn't praise every rep, so it isn't annoying."

### 4. A form error (1:50–2:40)
*[The mover lets the knees cave in, or leans the chest far forward. Mid-rep, the red banner flashes "Knees out!" (or "Chest up!") and is spoken. After the rep, the red card shows the error name and Gemini's cue, with the footer "Coach: Gemini (tuned)".]*

**Presenter:** "Now a mistake. You heard two things. First, an instant cue *during* the rep: that's computed on the device from the joint angles, so it's immediate and works offline. Then, after the rep, the fine-tuned Gemini coach gives a fuller correction. The card shows which model answered, here the tuned Gemini."

*[Point at the highlighted joints on the skeleton.]*

**Presenter:** "The joints involved are highlighted on the skeleton."

### 5. Visual Trainer (2:40–3:05)
*[Tap the red card ("See correct form"). The Visual Trainer screen shows the illustration and key points. Go back.]*

**Presenter:** "If you're not sure what the cue means, tap it. A Gemini image model shows the correct form for that exact error."

### 6. End set: the between-set coach (3:05–3:50)
*[Tap **End set**. The rest sheet shows "Coach is reviewing your set…", then the form score, headline, "Went well", "Next set" and the rest countdown, and the voice reads the summary.]*

**Presenter:** "When the set's done, we tap End set. Gemini reviews the whole set, rep by rep, and gives a form score, what went well, the one thing to fix next, and a rest time based on whether form broke down as the set went on."

*[Tap **Start set 2**. The voice says the focus cue, e.g. "Chest up, sit back." The mover does 2–3 better reps and gets "Good rep!"]*

**Presenter:** "Starting the next set, it reminds you of that focus, and here it praises the correction."

### 7. Push-ups (3:50–4:40)
*[End the workout, then go to Home, choose **Push-up**, then **I'm ready**. Laptop on the floor, 45° from the side. The mover does 2 good push-ups, then lets the hips sag: "Hips up!" banner, then Gemini's cue.]*

**Presenter:** "The same pipeline handles push-ups. It counts from the elbow angle, and here it catches the hips dropping, first instantly and then with Gemini's explanation."

### 8. Base vs fine-tuned (4:40–5:30)
*[Settings → Testing → Coach model: **Base**. Start a squat set. The mover does one rep half out of frame, or a borderline rep. Base Gemini still gives a confident cue or praise. Switch to **Tuned** and repeat: the tuned coach holds back or asks to reposition. The card footer shows which coach answered.]*

**Presenter:** "To show what fine-tuning changed, we can switch the coach to the original Gemini. With weak evidence, like a half-visible body, the base model still coaches confidently. Our fine-tuned model learned to hold back or ask for a better angle. On held-out test situations it picked the right action 93% of the time, compared with 78% for the base model."

### 9. Limitations (5:30–6:00)
*[Optional: dim the lights, so the skeleton jitters.]*

**Presenter:** "It has limits. In dim light the pose points get noisy. For lunges we only had correct examples to train on, so it counts lunges but doesn't classify lunge mistakes yet. And the classifier is much stronger on squats than on push-ups, because most public data is squats."

### 10. Summary and close (6:00–6:30)
*[End the workout, then the Session Summary (score ring, reps, "Fix this first"), then the Progress tab.]*

**Presenter:** "At the end you get a session summary and your progress over time. Four models work together: pose on the device, our fine-tuned image classifier on the device, our fine-tuned Gemini coach in the cloud, and Gemini image generation for the visuals. Thank you."

---

## If something goes wrong live

| Problem | Say / do |
|---|---|
| Skeleton doesn't appear | Check that the mover is fully in frame and the light is in front of them. Restart the session. If it still fails, the webcam isn't connected: show the backup recording. |
| Cards say "Coach: offline" | "The backend didn't answer in time, so the app fell back to on-device cues. A workout never stalls." Continue. |
| First reply is slow | "That first call wakes the cloud server up; the rest are about two seconds." |
| Reps not counted | The mover goes deeper and slower. Turn the mover further toward the side for squats. |
| The app crashes | Run ▶ again from Android Studio (about 20 s). Keep talking about the architecture slide meanwhile. |
