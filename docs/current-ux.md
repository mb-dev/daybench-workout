# The app today

What each screen shows and does. The rules behind it are in
[design-decisions.md](design-decisions.md); this page only describes. Update it
together with the screens.

## How a screen is designed

1. **On the Design Wall** (`DesignWall` scheme, `WorkoutApp/DesignWall/`): the
   real views with made-up data, next to every other screen.
   `WALL_CAPTURE=<dir>` writes every section as a picture.
2. **Approved there.** A lasting rule goes into `design-decisions.md`.
3. **Frozen** by the snapshot tests (`DesignWallTests`).

## Where things are

Four tabs: **Home**, **Session**, **Progress**, **Program**. The tab bar is hidden
while a workout runs. Settings opens from Home, the coach from Home and from a
running workout, when the connected computer has one.

`AppRoute` lists every screen that can be pushed.

## First screen

Shown while no program is chosen (`WelcomeView`): **Start a ready-made
program**, **Connect my computer** ("Needs a Mac and some setup"), or look
around with sample data. Nothing asks for a permission here.

- **Connect my computer** links to
  [connect-your-computer.md](connect-your-computer.md), scans the code or takes a
  pasted link. A phone that is already connected, for example after installing
  the app again, goes on with that computer.
- **Sample data** runs on its own store in memory (`SampleData`). A bar above
  every tab says so and has **Leave**.

## Home

- **Today** (`TodaySection`, the same on the Session tab):
  - a workout day: the workout and **Start**;
  - no workout logged ever: the program's first workout, on any day;
  - a later rest day: "Rest day. Next: <workout>, <day>", **Start <workout> now**,
    and the walk as the quiet choice. On a rest day the coach set, starting is
    the quiet choice;
  - done today: "Done today: Pull ✓ 16 sets", **See workout**, and what comes
    next. Read from logged workouts only.
- **This week**: what was logged each day.
- **Strength**: estimated max per lift the program repeats, once there is one.
- **Recent and upcoming**. An easy walk is not listed as an upcoming workout.

## Workout

`SessionRailView` is one list, the same for sets by sets, circuits, mobility and
cardio. The line at the top says where you are: "Set 1 of 16" (or Round,
Exercise, Part).

- **Log a set** in two taps: the circle opens the number pad on the target, ✓
  logs it. Tapping a number opens the pad on that number. The first time an
  exercise needs a weight, the pad says how to pick one. The calculator is behind
  a key.
- **Correct or remove**: tap a logged set, of any exercise. **Remove set** can be
  undone until the next step. An emptied number turns ✓ off and says why.
- **Rest** starts by itself: −15 s, +30 s, **Skip rest**, and **Undo skip**
  afterwards. During the first rest the app asks whether to alert when a rest
  ends. The alert comes when the phone is locked or another app is in front.
- **Tempo drills** show the phase in words and the seconds large, with clicks.
- **Watch**: nothing without a paired Watch, one grey line when it is not
  connected.
- **End** asks: **Save and finish**, **Keep training**, **Discard**.
- **After a restart** with a workout under way: **Continue** or **End workout**,
  which keeps every logged set.
- **Finished**: a win shows on its row for two seconds during the workout; the
  end screen lists what was done, for example "Pull done. 3 min · 16 sets ·
  5 exercises".

## Progress

Workouts done, strength, easy cardio, mobility, body weight, exercises and
timing. A percentage appears after four full weeks. A rest cut
short is never a skipped exercise.

- **Past workout**: every set, to correct or remove; the workout can be deleted.
- **Body weight**: what it is now, how it moved since the program began, and
  every entry with where it came from.

## Program

Where the program is, this week, and what changes ahead: only rotations, easier
weeks and test weeks the program defines. A program without any says how it
moves on instead. A day opens the workout, where exercises can be configured
("Changes are saved as you make them.") and two days can be swapped when one of
them has a workout.

## Settings

⚙ on Home. One page of rows; each says how things stand and opens one page.

- **Places**: every gym, how many machines it has and how many still need
  weights, which one is usual, and **Add a place**. A new install starts with one
  gym, "My gym".
- **Program**: which one runs, where it came from, the day week 1 began, the next
  program, and how it makes you stronger. ⚙ on the Program tab opens the same page.
- **Weights**: lb or kg. What was logged keeps its unit.
- **Computer and coach**: **Scan the code** or **Paste a link instead**; once
  connected, when it last got everything, **Send now**, **Check for a new
  program**, **Send everything again**, the daily Health summary, GitHub and
  **Disconnect**. When the computer does not answer it says so. A computer that
  shows no code can be typed in under "Type the address". See
  [progress-publishing.md](progress-publishing.md).
- **Apple Health**: runs and stairs, and body weight, each on or off.
- **Privacy** and **Help**.
- **Rest alerts** only after someone declined them.

## Outside the app

- **Apple Watch**: during a workout one screen with heart rate, time, the sets
  and Stop. Without one it shows today: "Pull. 5 exercises, 16 sets" with
  **Start**, "Rest day. Next: Legs, Friday", or "Done today: Pull, 16 sets".
  Start asks the phone, which owns every workout, to begin; when the phone
  cannot be reached it says so. **Reconnect** appears only while a workout runs on
  the phone without the Watch. The phone sends today and the six days after it;
  another day is never shown as today.
- **Live Activity**: the exercise, the target, "Set 3 of 16" and the rest clock.
- **Widget**: the same answer Home gives, in two lines, and the week.

## Permissions

Each is asked when the person first uses what needs it: Apple Health at the
first workout or body weight entry, notifications during the first rest, the
camera when scanning.
