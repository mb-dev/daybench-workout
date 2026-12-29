---
name: workout-program
description: Set up Daybench Workout for one person and write, publish and change their training program, so it appears in the app on their iPhone. Use when someone asks for a training or gym program in Daybench Workout, wants to connect their phone to this Mac, wants a change such as a hotel week, a swapped exercise, an extra day or a sore shoulder, or wants to connect the app's coach chat.
compatibility: macOS with Xcode, Python 3.9 or newer and git. A phone also needs Tailscale. Needs a clone of github.com/mb-dev/daybench-workout.
---

# A training program on someone's own phone

The person tells you what they want; you write plain JSON files on their Mac;
their own small server offers those files to the app on their phone. Nothing
goes through anyone else's computer.

## Find the clone

This folder is `skills/workout-program/` in a clone of the repository, often
reached through a link (`realpath` shows where). Run every command from the top
of that clone. If this folder was copied somewhere else, clone
`https://github.com/mb-dev/daybench-workout.git` to `~/daybench-workout` and
use the scripts there. Keep the clone out of Desktop, Documents, Downloads and
iCloud: macOS does not let a background server read those.

The person's files are in the **data folder**, `~/workout-progress` unless they
chose another. If they did, give it to every command that takes one
(`--data-dir`, or `--log` for the validator). The same goes for the server's
state folder (`--state-dir`) and port.

## What to do

| They want | Do |
| --- | --- |
| A program, and nothing is set up yet | Interview, then write and show the week, then [set up](references/setup.md), then publish |
| A program, and the phone is paired | Interview, then [write](references/writing.md) and publish |
| Something different for a day or a week, or a lasting change | [Change](references/changes.md) |
| To talk to a coach from the app | [Connect a coach](references/setup.md#connect-a-coach) |
| It is not showing on the phone | [When it does not appear](references/setup.md#when-it-does-not-appear) |

Check what is already there before asking or changing anything: `athlete.json`
in the data folder, and `python3 scripts/progress/pair.py --list`.

## Interview

Ask in one message, in plain words, and only for what they have not said:

1. What do you want from this: stronger, more muscle, fitter, moving better?
2. Which days, and how many minutes each time?
3. Where do you train, and with what? For dumbbells and machines, which weights?
   (A photo of the rack is fine.)
4. Does anything hurt, or has anyone told you to avoid something?
5. How long have you been lifting, and what do you use now for the lifts you know?

Take a sensible default for the rest and say which: start day, pounds or
kilograms, rest days. Do not ask about sets, splits or periodization.

**Pain or an injury.** Do not name what it might be, and do not promise that an
exercise is safe or will fix it. Say once that a doctor or physiotherapist
should look at it, before starting if it is new, getting worse, or came from an
accident. Ask which movements bring it on, leave those out, and choose others
they can do without pain, reading each `howTo` for positions that load the sore
part too. Tell them which choices you made because of it, and
to stop an exercise that hurts.

## Write, show, publish

Follow [writing](references/writing.md). In short:

```
python3 skills/workout-program/scripts/training.py start <new folder>
   ... write the files in that folder ...
python3 skills/workout-program/scripts/training.py check <folder>
python3 skills/workout-program/scripts/training.py publish <folder>
```

After `check` accepts the draft, show the week in plain words: each training
day with its exercises, sets and reps, about how long it takes, the starting
weights, and what you decided for them. No ids, file names or JSON. **Publish
only after they say yes.** If they ask for a change, change the draft and show
it again.

Then have them open the app, and ask whether the program is there. If no phone is
paired yet you can still publish; the phone takes it when it is.

## Always

- Say what is about to change on the computer, and how to undo it, before doing
  it. Showing a plan or writing a draft needs no permission.
- `sessions/`, `cardio/` and `bodyweight/` hold what was really done. Only the
  phone writes there. A schedule or plan never shows that something was done.
- Do not put a person's files in the clone or anywhere public.
