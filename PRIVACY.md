# Privacy policy

Daybench Workout, for iPhone and Apple Watch. Last changed 29 December 2026.

The developer is Moshe Chen. **The developer receives none of your training or
health data.** There is no account with the developer, no developer server, no
advertising, no analytics and no tracking. Your data is never sold.

Your data stays on your iPhone and Apple Watch unless you turn on one of the
connections below.

## What is kept on your phone

- The workouts, sets, cardio, notes, body weight and goals you log, and the
  heart rate recorded during a workout.
- Your program, gyms and settings.
- If you use a coach, the chat with it.
- If you sign in to GitHub or connect your computer, the key for each. Keys from
  signing in and pairing are in the iPhone's Keychain; a token you type yourself
  is kept with the app's settings.

If you back up your iPhone, to iCloud or to a computer, the backup includes the
app's data. Your backup settings control that. The app itself stores nothing in
iCloud.

"Look around with sample data" on the first screen shows made-up workouts. They
are kept in memory only: they are not saved, not added to Apple Health and not
sent anywhere, and they are gone when you leave.

## Apple Health

iOS asks you before the app can read or write anything, and you choose each
type. The app works without it.

| What the app reads | Why |
| --- | --- |
| Heart rate, during a workout | To show it and to guide cardio |
| Body weight | To set targets for bodyweight exercises and show your trend |
| Runs and stair climbs from the last six months: time, distance, active energy and average heart rate | To add them to your cardio history, if you turn on "Runs and stairs" under Settings, Apple Health |
| Sleep, resting heart rate, heart rate variability, steps, exercise minutes, active energy, VO2 max and body weight | Only to send your own computer one summary per day, if you turn on "Daily Health summary" |

The app writes to Health the workouts you do with the Watch, with their distance
and active energy, and the body weight you log in the app.

Health data is never used for advertising, marketing or data mining, and is
never given to the developer.

## Your own computer, if you connect one

Nothing is sent to a computer until you enter its address or pair with it. The
computer and its software are yours to run; the developer has no access to them.

Once connected, the app sends that computer:

- finished workouts and cardio, with notes and heart rate,
- body weight and imported runs and stair climbs, **including those that came
  from Apple Health**,
- your gyms, units and program start dates, and the name of your device when you
  pair.

The daily Apple Health summaries in the table above go only if you also turn on
"Daily Health summary". That is off until you turn it on, and the
first time it sends the whole history you gave access to.

Pairing uses an encrypted (HTTPS) connection. If you type a plain `http://`
address instead, use it only over a private, encrypted network such as a VPN.

## The coach, if you connect one

The coach is a command you choose to run on your own computer. When you send it
a message, the app sends your computer the message, the date, today's workout
and, during a workout, the current exercise and its sets.

**The coach may send your messages and your training data to the AI provider
you chose**, for example Anthropic if you use Claude. Training data can include
body weight and heart rate, also from Apple Health. That provider handles it
under your own agreement with it and its own privacy policy; read it before you
connect a coach. Connect only a provider that you are satisfied protects your
data at least as well as this policy does. The coach command for Claude that
comes with this project can read the training folder, but not the folder with
the daily Apple Health summaries.

Without a coach connected to your computer, nothing goes to an AI provider.

## Other services

- **GitHub**, if you sign in to load a program from a repository. The app asks
  GitHub for your account name and reads the files you point it at. It sends
  GitHub no training or health data.
- **YouTube**, when you tap an exercise video. It opens outside this app, in the
  YouTube app or your browser, under
  [Google's privacy policy](https://policies.google.com/privacy). No video plays
  inside this app, and it sends YouTube nothing about you or your training.
- **Strength Level**, when you tap a link to its strength standards. It opens in
  your browser.
- **Apple**, if you agree to share crash reports and usage with developers, or
  send feedback through TestFlight. The developer can see those crash reports
  and that feedback, and uses them only to fix the app.

The camera is used only to read a pairing code; no picture is kept or sent.
Spoken cues are made on the phone and the app never records sound.

## How to stop sharing

- **Your computer and the coach:** Settings, Computer and coach, **Disconnect**.
  Sending stops; a coach's answer already under
  way on the computer may still finish.
- **Apple Health summaries only:** turn off "Daily Health summary"
  on the same screen.
- **Apple Health altogether:** in the Health app, open your profile, Apps, then
  this app. You can also turn off "Runs and stairs" and "Body weight" in the app under
  Settings, Apple Health.
- **GitHub:** Settings, Computer and coach, GitHub, **Sign out**. You can also remove the app under GitHub's
  settings.

## How long data is kept, and how to delete it

The app keeps your data until you delete it.

- **One workout, cardio session or body weight you logged:** open it in the app
  and delete it. A connected computer moves its copy to a folder named
  `removed`, which you can empty there. A copy saved in Health stays.
- **Everything on the phone:** first disconnect your computer and sign out of
  GitHub, which removes their keys from the Keychain, then delete the app.
- **In Apple Health:** delete it in the Health app.
- **On your computer:** delete the server's data folders, by default
  `~/workout-progress` and `~/health-data/apple-health`.
- **At an AI provider or GitHub:** delete it with them.
- **From an older test version:** earlier versions had an "iCloud Export"
  button. If you used it, that copy is in your own private iCloud storage. The
  developer cannot read it. See [support](SUPPORT.md#old-icloud-export).

The developer holds no copy, so there is nothing for the developer to delete.

## Children

The app is not made for children and does not knowingly collect their data.

## Not medical advice

The app is for general fitness. It does not diagnose or treat anything. Check
with a doctor before you start a program or make a medical decision.

## Questions and changes

Ask in the project's
[GitHub issues](https://github.com/mb-dev/daybench-workout/issues). **Issues are
public: do not post health details, training logs, pairing links or tokens.**

Changes to this policy are made in this file, and its
[history](https://github.com/mb-dev/daybench-workout/commits/main/PRIVACY.md)
shows each one.
