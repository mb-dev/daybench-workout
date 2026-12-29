# Write a program

Formats are described where they are kept; read the one you need.

| File in the draft | Format |
| --- | --- |
| `gyms/<id>.json` | [sample gym](../../../content/gyms/sample-gym.json), [gyms](../../../docs/progress-publishing.md#gyms-both-ways), [`Gym.swift`](../../../WorkoutCore/Sources/WorkoutCore/Gym/Gym.swift) |
| `definitions/programs/<id>.json` | [schema](../../../scripts/program-schema/program.schema.json), [the starter program](../../../content/programs/bodybuilding-starter.json), [a program with rounds](../../../scripts/program-schema/sample-program.json) |
| `definitions/packs/<id>.json` | [a small pack](../../../content/packs/exercises-strength-v2.json), [`ExercisePackSchema.swift`](../../../WorkoutCore/Sources/WorkoutCore/Content/Schema/ExercisePackSchema.swift) |
| `week-plans/<Monday>.json` | [week plans](../../../docs/progress-publishing.md#week-plans-laptop-to-phone) |
| `athlete.json` | [the athlete file](../../../docs/progress-publishing.md#the-athlete-file-both-ways) |

## 1. Start a draft

```
python3 skills/workout-program/scripts/training.py start ~/workout-draft-<date>
```

The draft has the data folder's layout and holds a copy of what is there. Work
only in the draft.

## 2. The gym

List what is there and nothing else: the app offers only exercises and weights
the gym has. Give each rack's real sizes; dumbbell sizes are for one dumbbell.
`equipment` takes `barbell`, `dumbbell`, `kettlebell`, `cable`, `keiser`,
`machine`, `rings`, `bodyweight`, `plate`, `bench`, `rack`, `bike`. A selector
machine goes under `machines` with its exercises and stack; so does a pull-up or
dip station, with the added weights it can take (`"field": "added"`). Listing
`machine` or `cable` under `equipment` instead counts every machine or cable
exercise as possible, at any weight. Do that only when they do not know the
stacks, and then choose just what they told you is there. `bench` does not say
whether it tilts, so keep a flat bench in mind yourself.

## 3. Pick exercises

This lists every exercise possible in that gym: pattern, id, name, what is
counted, and the load fields it takes.

```
swift run --package-path WorkoutCore --build-path "${TMPDIR:-/tmp}/daybench-workout-validate" \
  validate-program --exercises <draft>/gyms/<id>.json --log <draft>
```

The first run builds the checker and takes a few minutes. Read the `howTo` of
what you choose in `content/packs/`: it tells what the list does not, such as a
bench that must tilt, kneeling, or sliders.

Add an exercise of your own only when nothing listed does the job. Put it in a
pack in the draft, with an id no bundled exercise has, and write its `howTo`
yourself. Copy the shape of the small pack above; `evidence` needs all its
fields, in your own words. Never copy or edit a bundled pack.

## 4. The program

- **Every weekday needs a day.** Give days without training a rest day like
  `bb-rest` in the starter program.
- **Strength days** use `"roundStyle": "stations"`. For short sessions, group
  three or four exercises that do not tire each other in one `rounds` item, with
  a `rest` in `betweenRounds`; keep each group in one part of the gym. For
  straight sets, use `"ordering": "slotMajor"` with `restSeconds`, as the
  starter does.
- **Progress** comes from the log: reach the top of the rep range, then the app
  adds the gym's next weight. `"progressionGate": "allSets"` keeps one weight
  for all sets and suits most people. Without it the app ramps up to one top
  set. When dumbbells jump a lot, use a wider range, such as `8-15`.
- **`pool`** is what they may swap to in the app. Offer two or three, including
  something for a busy or smaller gym.
- **Always write `periodization`.** Without it the program gets a 12-week cycle
  with a test week. For a plain repeating week use `{"weeksPerWave": 4,
  "wavesPerCycle": 1, "deloadWeeks": [], "testWeeks": []}`. With more than one
  entry, `variants` move on each wave. A deload week changes only slots with
  `deloadVariants`; it does not take sets away.
- **If they often miss days**, `schedule.visitOrder` offers the most important
  session first, whatever the weekday.
- **One exercise, one rep range.** Targets come from the last time that exercise
  was done, on any day. Heavy bench on Monday and light bench on Thursday would
  share one weight; use another variation for the second.
- **Reps are seconds** for what the list counts in seconds, such as a plank.
- **Cues.** A `note` in a slot's `scheme` stays with the program, so put what
  matters every time there. A week plan's note lasts one week.
- **Ids are for good.** The log refers to program, day and slot ids. Choose plain
  ones (`squat`, `row`), unique in the program.

**Time.** Count about 40 seconds for a set, twice that when each side is done
separately, 20 seconds to change exercise, plus the rests, 5 minutes to warm up,
and two or three lighter sets before a heavy lift. If it does not fit their minutes, take work out.

**A beginner** does well with two or three full-body days, five to seven
exercises each, two or three sets, and reps left in reserve.

## 5. Starting weights

A program holds no weights. Give the ones they told you as `load` in a week plan
for the first week, and again for the second in case they miss a day. `total` is
one dumbbell, or the bar with its plates. Use a weight the gym has. If they do
not know, leave `load` out and add a `note` such as "Pick a weight you could
lift three more times"; you may name a careful first try there. Say so when you
worked a weight out from another lift.

A `load` shows only until the app has something to go on. That is a logged set of
the exercise, or of another with the same pattern and equipment, so after Monday's
dumbbell bench press, Friday's incline dumbbell press may show a weight worked
out from it.

## 6. The athlete file

`programs` gets an entry with the program's id and start date, next to those
already there. The unit goes in `units`, the gym's id in `usualGym`. Leave
`updatedAt` alone; publishing sets it.

Program weeks run Monday to Sunday, and the week of the start date is week 1.
The program becomes active on its start date, not before. Until
then a phone that is new to the app shows the app's own starter program (push,
pull, legs), and theirs is listed under Settings, Program as next. Say so if they start later,
or offer a start date in the current week.

## 7. Check, show, publish

```
python3 skills/workout-program/scripts/training.py check <draft>
python3 skills/workout-program/scripts/training.py publish <draft>
```

`check` refuses what the app would refuse or quietly drop, and prints the normal
week, without days off, moved days or coach workouts.
It cannot judge whether the program suits the person: go through their answers
once more, one by one, before showing it. `publish` needs their yes. After it,
delete the draft.
