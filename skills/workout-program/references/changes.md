# Change a program

First read what they really did: `SUMMARY.md` in the data folder, then the
session files it names
([how to read them](../../../scripts/progress/README.md#how-an-agent-should-read-it)).
Then start a draft, as in [writing](writing.md#1-start-a-draft), so the change is
made on what the phone has now.

| Change | Make it with |
| --- | --- |
| One date: other exercises, less work, another place | a [coach workout](../../../docs/progress-publishing.md#coach-workouts-laptop-to-phone) in `workouts/` |
| One week: days off, moved days, a note | a [week plan](../../../docs/progress-publishing.md#week-plans-laptop-to-phone) in `week-plans/` |
| From now on | the program file, with a higher `version` |
| A different program | a new program file with a new id, and a new entry in `athlete.json` |
| Another start day | `startDate` of the program's entry in `athlete.json` |

A week plan's exercise and rep choices are fixed once its week has begun, and
carry on into later weeks that have no plan. For a change during this week, or
one that must end, use coach workouts, one per date. If a week already has a
plan, edit that file; there is one per week.

Check, show and publish as for a new program. To see one coach workout as the
person will see it, with a warning when a weight is well above the last one
logged or there are more than 15 working sets (a hint; fine when the program's own
days have as many and it fits their time):

```
swift run --package-path WorkoutCore --build-path "${TMPDIR:-/tmp}/daybench-workout-validate" \
  validate-program --workout <draft>/workouts/<id>.json --log <draft> --program <program id>
```

(Copy the data folder's `sessions/` into the draft first for that comparison;
publishing ignores it.)

## A hotel week

1. Ask for the dates, which days they still want to train, and what the hotel
   has. If they do not know, plan for body weight only.
2. Add the hotel as a gym of its own. Leave `usualGym` as it is.
3. For each training date, write a coach workout with `"gym"` set to the hotel.
   When some exercises stay, adjust the program's day: `adjusts` and `changes`,
   with a new `note` where the exercise changes. When little stays, replace it:
   `blocks`, with `replaces` naming the program day it counts as. `title` and
   `place` belong to a replacement only.
4. In that week's plan, put a `note`, and `daysOff` for days without training.
   Move days with `schedule`: name both dates, the new one with the session and
   the old one with the rest day (or in `daysOff`), or both offer it. Ask whether
   today's session is already done. Read the notes of this week and the next again;
   they may no longer fit.

The phone takes workouts up to 28 days ahead. Afterwards the program goes on by
itself. Only the weights may need a word: an exercise done lighter at the hotel is
suggested at that weight next time. Use exercises the program does not have, or
put the usual weight in a `note` in the next week's plan.

## Swap an exercise

For one day, a coach workout with `move`. They can also do that themselves in the
app. For good, change `variants` in the slot, keep the slot's id, put the new
exercise in `pool`, and raise the version. The new exercise starts from its own
log, so give it a starting weight in a week plan.

## Add or drop a day

Add a day with a new id and put it in `schedule.days`, or point the weekday back
at the rest day. Keep a dropped day in `days`, since the log refers to it. Look at
the whole week again: two hard days in a row, and total work, may need changing
on the other days too. Raise the version.

## Something hurts

Follow "Pain or an injury" in [SKILL.md](../SKILL.md#interview) first. Then make
the smallest change for the days ahead: coach workouts for the next week or two
that `remove` or replace what brings it on, or do less of it, with a `why` in
plain words. Keep the rest of the session. Do not make it part of the program
until they know more, and ask again before the workouts run out.

## Undo a change

Delete a coach workout in a new draft and publish: the program's session comes
back, unless it was already started. The phone keeps a week plan it has, so
publish that again without the notes, days off or moves; exercises it chose stay
for a week that has begun. For a program, publish the earlier content
with a still higher version. Earlier gym and athlete files are in
`gyms/history/` and `athlete-history/`.
