# Progress publishing

How logged training reaches the laptop, so the weekly planner
can read what actually happened.

## What is published, and when

One JSON document per **closed** session (`isComplete == true`), per
standalone cardio log (one not attached to a session), and per body-weight
entry. In-flight sessions are never sent: they change on every logged set,
so a copy would be stale at once and a reader could mistake a half-written
session for the outcome.

A session document is self-contained: day, program, program content version,
week-plan id, the full resolved plan, every logged set (with `plannedItemID`
and the `slotID` it joins to, resolved at export time; `null` when it cannot
be joined), the targets frozen at session start, heart-rate average and peak,
activity timings, attached cardio logs. Cardio documents carry totals and
summaries (average and peak heart rate, watts at 130 bpm, zone seconds), not
per-second readings. Schema version line: `schemaVersion` 12 (cardio and
body-weight documents share the number, so they are sent once more).

A session that ran a coach workout carries `workoutID` and `workoutHash`,
the file's id and a hash of the content it ran. That is the only thing that
marks a workout done. A set whose weight the coach fixed records its target's
`source` as `prescribed`.

A session that ran as a planned date substitute (a home session standing in
for a scheduled one) names the day it counts as in `standsInForDayID`;
`dayID` stays the day actually run. `programVersion` is the program file's own
edition ("1.1") when the plan was resolved, next to the content hash in
`programContentVersion`. Both are `null`/absent on ordinary sessions. The
laptop's `index.json` carries them and `SUMMARY.md` marks a stand-in in the
Day column.

Publishing runs when a session ends and when "Send now" is tapped
(Settings, Computer and coach). It first asks the server what it has
(`GET /v1/index`) and sends the documents that are missing there or differ, so
a session edited later is sent again, and a computer that was emptied or
rebuilt gets the whole log back by itself. When the computer does not answer,
the app says "Could not reach <computer>"; it never says "up to date" without
having asked. A new pairing, or a computer that lost the whole log, also makes
the phone send every Apple Health month again.

Bytes are deterministic: sorted keys, stable ordering of sets, ISO-8601 UTC
dates (`Z`). A device-local offset would change every document's hash when
the phone changes time zone, so the planner converts to the owner's zone.

## Wire contract

```
POST {base}/v1/documents/{sessions|cardio|bodyweight}/{id}
Content-Type: application/json
X-Content-SHA256: <hex sha-256 of the body>
Authorization: Bearer <token>        (a paired phone's, or a typed one)
body: the document; its "id" must equal {id}

200 or 201  {"id": ..., "sha256": ..., "stored": true|false}
```

`stored: false` means identical bytes were already there. The server rejects
unknown kinds, ids outside `[A-Za-z0-9._|-]{1,128}` or starting with a dot,
bodies over 5 MB, a hash that does not match, and non-JSON. `GET /v1/index`,
`GET /v1/documents/{kind}/{id}` and `GET /healthz` exist for convenience. The
files on disk are the interface; see `scripts/progress/README.md`.

The phone treats a reply whose hash differs from its own as a failure. A
server that answers `GET /v1/index` with anything but the list is taken as one
that has none: the phone then goes by the hashes it acknowledged, per server URL.

### Taking a document off the computer

```
DELETE {base}/v1/documents/{sessions|cardio|bodyweight}/{id}
Authorization: Bearer <a paired phone's token>
200  {"id": ..., "removed": true|false}
```

When someone deletes a workout, a cardio entry or a body weight in the app, the
phone remembers that id and asks for this at its next contact. The server moves
the file to `{data-dir}/removed/{kind}/{id}.{time}.json` and leaves it out of
`index.json` and `SUMMARY.md`; it erases nothing. What is in `removed/` was taken
back by the person and does not count as training.

- Only that explicit delete does this. A document the phone merely does not
  have, or an empty, new or reinstalled phone, removes nothing.
- Only paired phones may ask, also on a server that is otherwise open;
  `removed: false` means it was not there.
- Sending the same document again stores it again.
- An older server answers 501. The phone keeps the request for later, still
  sends everything else, and says "1 deleted here but still there". An older
  app never asks.

## Pairing

Each phone gets its own token from a link that works once.

```
pair.py --url https://workout.<tailnet>.ts.net
    https://workout.<tailnet>.ts.net/pair/<24 hex digits>
```

```
GET  {base}/pair/{code}      a page: on a phone one button that opens the app,
                             on a computer a QR code of the same link.
                             410 once used or expired. Opening it uses nothing.
POST {base}/v1/pair          {"code": ..., "device": ...}
    200 {"token": ...}       403 when the code is wrong, used or expired
```

The app takes `workout://pair?url=<server>&code=<code>` (the page's button) or
the `https://…/pair/<code>` link itself (scanned or pasted under Progress,
Computer and coach). It accepts HTTPS only, except for a server on the device itself. The
token and the server's address are kept in the Keychain; the token is sent to
that address and no other, and wins over a typed one. Pairing sets the publish
address and syncs at once. A pairing outlives a deleted app: installed again,
the app takes the address from it and goes on.

A code lasts ten minutes. The server stores only hashes of codes and tokens, in
`--state-dir` (`~/.config/workout-progress`), which may not be inside the data
folder. Neither is logged. `pair.py --list` shows the paired phones and
`pair.py --remove <id>` stops one at its next request: the app then says "Connect
this phone again" and keeps everything on the phone. **Disconnect** (Settings, Computer and coach)
stops it from the phone's side: the address, the token and the Apple Health
switch are cleared, and what is on the phone stays.

**Which routes need a token.** The coach routes always need a paired phone's,
also on the computer itself. Every other route stays open, as before pairing
existed, until the server is started with `--require-pairing`; then they need a
paired phone's token (or the shared one). With `--token-file` they need the
shared token or a paired phone's. `/healthz`, `/pair/{code}` and `/v1/pair`
need none.

## Coach chat

A panel in the app (the speech bubble on Home and in a running session),
shown when the paired server has a coach (`--coach "<command>"`).

```
POST {base}/v1/coach/messages
    {"id": <made by the phone>, "text": ..., "context": {...}}
    200 the message as the server has it
GET  {base}/v1/coach/messages?after=<cursor>[&wait=<seconds, at most 25>]
    200 {"cursor": N, "messages": [{"id", "text", "context", "at", "status", "reply", "error"}]}
```

Both answer 401 without a paired phone's token and 404 when no coach is
connected. `status` is `queued`, `working`, `done` or `failed`. `GET` returns
the messages that changed after the cursor, waiting for one when there is none;
a cursor past the end starts over. Text is at most 4000 characters.

`context` holds lines of text: `date`, `dayID`, `dayName`, `workoutID`, and in a
running session `exercise` (the current one or ones) and `sets` (what was
logged for them). The panel says what is included.

An `id` is taken once: posting it again changes nothing, except that posting a
failed message again is Retry. Messages the phone cannot send wait on it and go
once, in order. The server keeps the chat in `{data-dir}/coach/chat.json`
(owner-only, in no index) and answers one message at a time. A message being
answered when the server stops is asked again when it starts.

**The command** gets one message as JSON on standard input, `{"id", "text",
"context", "prompt", "dataDir"}`, and prints the reply. `prompt` marks the
message as coming from the Daybench app and sets the context apart from the
owner's words; it is the same on every attempt. A reply that is only
`NO_REPLY` is no text. A non-zero exit fails the message with the last line of
standard error, as does running longer than `--coach-timeout` (900 s).

After a reply, or a failure, the phone checks for new definitions, week plans
and workouts at once, so "change today" shows on Home. A session already
running keeps its plan.

- `integrations/orca.py --bot workout --chat Coach` sends the message to that
  Orca chat (`orca agent send`, `wait`, `read`) and returns the final message of
  the turn that took it, so the conversation reads the same in Orca. A slow turn
  is waited on, never sent again: the send's request id is kept until the
  message is settled, so Retry and a restart wait on the first send. The chat
  must be open.
- `integrations/claude.py` runs `claude -p`, continuing one session. Its tools
  are Read, Glob, Grep, Write and Edit; it may read the data folder and write
  only `workouts/` and `week-plans/` there; anything else is refused, and no
  user settings or MCP servers are loaded.

## Apple Health daily summaries (phone to laptop)

One file per calendar month with one entry per day: sleep, resting heart
rate, heart rate variability, steps, exercise minutes, active energy, VO2 max
and body weight. Daily totals and averages only, never single readings. For
the owner's health bot; the planner does not use it.

Off until "Daily Health summary" is turned on (Settings, Computer and coach).
The switch needs a laptop address, and turning it on asks iOS for read access
and sends the whole history, newest month first.

```
POST {base}/v1/health/daily/{YYYY-MM}      same headers and replies as documents
```

The body is `{"schemaVersion": 1, "kind": "health-daily", "id": "2026-11",
"units": {...}, "days": [...]}`. The format is defined in
`WorkoutCore/Sources/WorkoutFlow/Export/HealthDailyDocument.swift` and
checked by `health_daily_problem` in `scripts/progress/server.py`. A day:

```json
{"date": "2026-11-03", "timeZone": "America/Los_Angeles", "partial": false,
 "sleep": {"asleepMinutes": 431, "bedtime": "2026-11-02T23:12:00-08:00",
           "wakeTime": "2026-11-03T06:48:00-08:00"},
 "restingHeartRate": 58, "heartRateVariability": 41.5, "steps": 8042,
 "exerciseMinutes": 36, "activeEnergy": 512.4, "vo2Max": null, "bodyWeight": null}
```

How to read it:

- Every day from the first with any data to today is listed, with every
  field. `null` means no data, never zero, and never says why: iOS does not
  tell an app that access was refused. `sleep` is always an object; without
  sleep its three values are `null`.
- `partial` marks the day that was still in progress when the file was made.
- `date` is the calendar day in the phone's time zone when the file was made,
  named in `timeZone`. Days spent in another zone are cut at the current
  zone's midnight.
- Totals and averages come from Health's own statistics, which merge phone
  and watch.
- Sleep belongs to the day it ends. Only asleep stages count, and overlapping
  sources count once. `asleepMinutes` includes naps; `bedtime` and `wakeTime`
  bound the longest sleep, where gaps under 60 minutes do not end it.
- `days` is empty when everything in a sent month was later deleted.

When it runs: on opening the app or returning to it, after a session's own
documents were sent, and after "Send now". "Send everything again" sends every month
again. It runs off the main thread, and a failure on either side does not
touch the other. iOS's access sheet never appears during a workout.

What is sent: the last seven days' months are computed every time. Older
months are computed again when Health reports added samples in them; for a
deletion, which Health reports without a date, that metric's history is
compared with what was last computed. A month is sent only when its bytes
differ from what this address acknowledged. Progress is saved per month, so
closing the app resumes there. The record is left out of backups, so a new
phone starts over.

Failed reads, including a locked phone, mean "try later": a month is only
made when every query answered. iOS 27 can share only recent data ("Past 30
Days and Future Data"). The files then start at the first whole shared day,
the status line gives the date, and narrowing access later leaves months
already sent as they are. Turning a type off entirely cannot be told from
having no data: its values become `null` in months computed after that and
return when access does.

Health keeps deletions for a limited time. If the app is not opened for very
long, turn the switch off and on to read everything again.

## Definitions (laptop to phone)

The same server offers program and exercise-pack files, read-only, so a
newer edition authored on the laptop reaches the phone without an app build.

```
GET {base}/v1/definitions
    [{"kind": "programs"|"packs", "id": ..., "version": "1.1", "sha256": ...}, ...]
GET {base}/v1/definitions/{programs|packs}/{id}      the file's exact bytes
```

Same token check as every other GET. Files live under
`{data-dir}/definitions/programs/` and `.../packs/`; `id` and `version` are
the file's own fields (`version` defaults to `"1"`), `sha256` is of the bytes
served. Files that are not valid JSON, declare the wrong `kind`, an unsafe
`id`, a malformed `version`, or share an id with another file are not
offered. There is no HTTP upload: `scripts/progress/offer-definitions.py`
copies the repo's `content/programs` and `content/packs` in, refusing to
replace an offered edition with an older one. A file with a top-level
`"since": 2` is listed only for requests carrying `X-Workout-Content: 2` or
higher, so an app that cannot use it is not handed it.

The phone checks the index at launch, on returning to the foreground and
after each publish, using the base URL and token already set for publishing.
For each definition whose offered edition is higher than the active one it
downloads the file, checks the hash and that it is the edition offered, then
validates the whole resulting content set through the importer: one bad file
refuses every file of that check. Activated files live in Application Support
and come back at launch. A definition from a lower layer is never replaced
by an equal or older one (built-in wins ties), nothing changes while a session
is in progress, and an unreachable, refused or invalid check leaves the active
definitions untouched. Settings shows the active program edition and the last
check's result.

Precedence, lowest first: the app's built-in files; a GitHub-activated
directory (its files win over built-ins by file name, as before); laptop
definitions, which replace the same program or pack from a lower layer only
at a strictly higher edition.

## The athlete file (both ways)

`{data-dir}/athlete.json`:

```json
{"schema_version": 1, "kind": "athlete", "updatedAt": "2026-03-01T10:00:00Z",
 "units": "lbs", "usualGym": "garage",
 "programs": [{"program": "my-program", "startDate": "2026-03-02"}]}
```

The latest start day that has come is the active program; a later one shows on
Settings, Program as next. A program chosen on the phone afterwards stays.

```
GET {base}/v1/athlete     the file, or 404
PUT {base}/v1/athlete     body: the file; answers with the version now current
```

Both need a paired phone's token. A gym chosen or a start date changed on the
phone is sent back; the later `updatedAt` wins and the other version is kept
in `athlete-history/`. The first file a phone receives does not move start
days the phone already recorded.

A phone whose program is not in the app says it is getting the training from
the computer (or, unpaired, how to connect), plans nothing, and keeps its
history, until the athlete file, its programs and packs and its gyms have all
arrived.

## Week plans (laptop to phone)

```
GET {base}/v1/week-plans      every *.json in {data-dir}/week-plans whose kind is "week-plan", as one array
```

A week plan is the coach's overlay for one Monday-to-Sunday week of one
program (`WeekPlan` in `WorkoutCore`). It can carry:

- `note`: one line for the week, shown on Home's Today card.
- `daysOff`: `{"2026-11-20": "Flying"}`. That date shows "No workout" with
  the reason on Home, in Upcoming and on the Program tab. It is a plan, not a
  record: nothing is logged or inferred, and "Train anyway" still starts the
  session.
- `schedule`: `{"2026-12-17": "friday", "2026-12-18": "thursday"}`. That date
  offers the named program day instead of its weekday's own. Dates must be
  inside the plan's week and the day must be one of the program's weekly
  days. A plan, not a record: nothing is logged, skipped or counted because
  of it, and a strength day moved onto a date is still offered by visit
  order. A swap the athlete makes on the phone wins over it.
- `days.{dayID}.note`: a line for that session, shown on the Today card and
  at the top of the running session.
- `days.{dayID}.slots.{slotID}.note`: a coach note for one exercise, shown on
  that exercise while it is the current row, next to the program's own cue.
- `days.{dayID}.slots.{slotID}.exerciseID` / `reps`: the planner's picks.
- `days.{dayID}.slots.{slotID}.load`: a suggested starting load,
  `{"field": "assistance", "value": 70, "unit": "lbs"}`. `field` is `total`,
  `added`, `assistance`, `air`, `iron` or `band` and must be one the slot's
  exercise logs; `value` is greater than zero; `unit` is `lbs` or `kg`. The
  app shows it, at the bottom of the rep range, only when it has no target
  of its own, and never treats it as history (planner rule 24). A session
  that used one records the target's `source` as `coach`.

A whole file, `week-plans/2026-03-02.json` (`weekStart` is that week's Monday):

```json
{"kind": "week-plan", "schemaVersion": 1, "programID": "my-program", "weekStart": "2026-03-02",
 "note": "First week: keep it easy.",
 "daysOff": {"2026-03-06": "Travelling"},
 "days": {"upper": {"note": "Warm up for five minutes.",
                    "slots": {"press": {"load": {"field": "total", "value": 25, "unit": "lbs"}},
                              "row": {"note": "Pick a weight you could lift three more times."}}}}}
```

The phone fetches the list in the same check as definitions (launch,
foreground, after each publish) and installs each plan through
`WeekPlanStore.install`. A plan for a program that is not installed, a slot
or exercise that does not exist, or a day off outside the plan's week refuses
that check and is reported under "Check for a new program". Once a week has begun its exercise and
rep-range picks are frozen; notes, suggested loads, days off and the schedule
can be revised at any time.
Notes, days off and the schedule apply to their own week only; picks carry
forward when the next week has no plan.

Check a file before saving it:

```
cd WorkoutCore && swift run --build-path /tmp/wk-main-build validate-program --week-plan <file.json>
```

`validate-program` reads the athlete's programs, packs, gyms and athlete file
from `--log <data folder>`, or `~/workout-progress` when that has
`definitions/`.

`validate-program --data-folder <folder>` checks everything in such a folder
together, and refuses what a phone would drop or show without saying so: a start
date that is no date, a program or gym that is not there, equipment the app does
not know, a lift the gym cannot do or a suggested load it cannot make.
`validate-program --exercises [<gym.json>]` lists the exercises there are, or only
those possible at that gym.

## Coach workouts (laptop to phone)

```
GET {base}/v1/workouts
    {"workouts": [<each file in {data-dir}/workouts>], "skipped": [<ids not offered>]}
```

Same token check as every other GET; 404 when there is no `workouts` folder.
A file that is unreadable, is not a workout, or whose `id` differs from its
name is listed in `skipped`.

A coach workout is one dated file, `workouts/<id>.json`, sitting above the
program and below the athlete: the athlete's own swaps and "Use the
program's version" win over it, and it wins over a day off. One file per
date. It either adjusts the program's session or replaces it, never both.

An adjustment names a program day and changes slots by id:

```json
{"schemaVersion": 1, "kind": "workout", "id": "2026-12-30-bonus-c",
 "date": "2026-12-30", "adjusts": "wednesday", "why": "Shoulder was sore.",
 "changes": {
   "pv-c-press": {"rounds": 2, "load": {"field": "air", "value": 25, "unit": "lbs"},
                  "note": "Stop if it pinches."},
   "pv-c-legs": {"reps": "10-12"},
   "pv-c-triceps": {"remove": true}},
 "add": [{"type": "sets", "id": "extra", "rounds": 2,
          "items": [{"id": "curl", "move": "bb-hammer-curl", "reps": "10-15"}]}]}
```

A change may also carry `move`, `sets` (one `{reps, load}` per round) and
`ramp`. Anything left out stays as the program has it.

An adjustment may also say what runs between the session's rounds, with
`between`, in the same item format as a replacement's sets block:

```json
{"schemaVersion": 1, "kind": "workout", "id": "2026-12-28-priority",
 "date": "2026-12-28", "adjusts": "monday", "why": "Hamstrings were short.",
 "between": [{"type": "move", "move": "dead-hang"},
             {"type": "rest", "seconds": 45}]}
```

- It is for the main block, the day's first that repeats: the three lifts on
  a strength day, the main drills on a mobility day. The
  other blocks, and a rest inside a round, stay as they are.
- It **replaces** whatever the program runs between those rounds, stretch or
  rest, and nothing is added on top. The list is all that happens there, so
  for a hold and then some rest, write both.
- It runs after every main round except the last, also when `changes` alters
  the number of rounds.
- It is refused on a replacement, on a day with no repeating rounds, when the
  same file leaves the main block fewer than two rounds, when empty, and for
  the same bad entries a replacement's `between` is refused for.
- An app built before this field ignores it and runs the program's own
  stretch, without saying so. A file with `between` alone it refuses as empty.

Taking work out (`remove`, or fewer `rounds`) also takes the rests it
strands: one left at the start or the end goes, and where two meet the
longer stays. Rests the program or the file itself put there stay.

The planner's catch-up circuit (rule 8) needs no field of its own: remove the
accessory slots and `add` the circuit, on each Priority date it applies to.

```json
{"schemaVersion": 1, "kind": "workout", "id": "2026-12-28-catch-up",
 "date": "2026-12-28", "adjusts": "monday", "why": "Bonus C has not run for three weeks.",
 "changes": {"pv-pri-erectors": {"remove": true},
             "pv-pri-shoulders": {"remove": true},
             "pv-pri-trunk": {"remove": true}},
 "add": [{"type": "sets", "id": "catchup", "rounds": 2,
          "items": [{"id": "pulldown", "move": "lat-pulldown", "reps": "8-12"},
                    {"id": "press", "move": "dumbbell-shoulder-press", "reps": "8-12"},
                    {"id": "rdl", "move": "single-dumbbell-romanian-deadlift", "reps": "8-12"}],
          "between": [{"type": "rest", "seconds": 60}]}]}
```

A replacement is a whole session:

```json
{"schemaVersion": 1, "kind": "workout", "id": "2026-12-29-hotel-push",
 "date": "2026-12-29", "title": "Hotel Push", "place": "Hotel gym",
 "why": "Travelling.", "category": "strength", "style": "stations",
 "replaces": "monday",
 "blocks": [
   {"type": "sets", "id": "main", "rounds": 3,
    "items": [{"id": "press", "move": "dumbbell-bench-press", "reps": "10-12",
               "load": {"field": "total", "value": 50, "unit": "lbs"},
               "note": "Lower for 3 seconds.", "swaps": ["incline-dumbbell-press"]},
              {"id": "row", "move": "one-arm-db-row", "reps": "8-12"}],
    "between": [{"type": "rest", "seconds": 90}]},
   {"type": "rest", "id": "pause", "seconds": 60},
   {"type": "move", "id": "walk", "move": "bb-easy-walk"}]}
```

`style` is `stations` or `circuit`. Items also take `sets` and `ramp` (three
rounds, no load). `between` entries are `rest` or a `move` with its own tempo
or duration. With `replaces`, finishing it counts as that program day.

What the phone does with a file:

- A `load` is the target exactly as sent, whatever the logbook says, and is
  never history. It goes when the athlete swaps the move.
- A change that sets `rounds`, `load`, `sets` or `ramp` drops the program's
  cue for that slot, which was written for the program's own sets and loads.
  The set count, rep range and wave stay. A change to only `reps` or only a
  `note` keeps the cue.
- It can be changed or deleted until it is started; deleting it brings the
  program's session back.
- It can be started early; once done it is not offered again on its date.
- A change to a slot the program no longer has is skipped and said on the
  workout; the rest applies.

The phone fetches the list after week plans (launch, foreground, after each
publish), never during a session. Each file is checked on its own: a bad one
keeps the last good version and "Check for a new program" names it and why. A 404 or an
unreachable laptop changes nothing. The phone keeps 14 days back and 28
ahead.

Check a file before saving it; the command prints the session as the athlete
will see it, refuses what the app would refuse, and warns about more than 15
working sets, a weight more than 10% above the last logged, a weight the
equipment cannot make, and a second workout on the date:

```
cd WorkoutCore && swift run --build-path /tmp/wk-main-build validate-program \
    --workout <file.json> [--log ~/workout-progress] [--program <id>]
```

A workout may name the gym it is for with `"gym": "<id>"` (see "Gyms"). The
app and `validate-program` then refuse a move that gym cannot do, or a load it
cannot make. `place`, free text, stays as before. A finished session records
the gym it ran at as `gymID`; sessions from before gyms have none.

The load `field` must be one the move logs: a Keiser press takes `air`, not
`total`.

## Gyms (both ways)

One file per place to train, `{data-dir}/gyms/<id>.json`: its `sections`
(what a plan keeps movement between low), `machines` (the moves each serves
and the loads it can be set to), `racks` (dumbbell, kettlebell, plates and bar,
fixed barbells, with their sizes; dumbbell sizes are one dumbbell) and other
`equipment`. `Gym.swift` is the schema.

```
GET {base}/v1/gyms         {"gyms": [<each file>], "skipped": [<ids not offered>]}
PUT {base}/v1/gyms/<id>    body: one gym; answers with the version now current
```

Both need a paired phone's token, whatever `--require-pairing` says. The phone
keeps its own copy, works offline, and sends what was changed on it at the next
check. The later `updatedAt` wins (none counts as oldest); the replaced or
losing version is kept in `gyms/history/`. A removed gym stays as a file with
`"deleted": true`, so the removal travels.

With no gym set up the app assumes every piece of equipment and standard racks.

## Security model

- Publishing is **off** unless a URL is set in the app, typed there or
  set by pairing. Nothing leaves
  the phone otherwise; users who never set it are unaffected.
- Apple Health needs its own switch as well as the address. The laptop never
  returns it: no GET, index, summary or log line carries it, and its files are
  readable by the owner's account only.
- The server binds to the machine's Tailscale address (loopback if there is
  none), never `0.0.0.0` by default. Only devices on the tailnet can reach it.
- With a Tailscale service in front (`scripts/progress/README.md`), the
  receiver listens on loopback only and the phone uses the service's HTTPS
  name, which any tailnet device can reach and nothing else can.
- Without a service, plain HTTP is intended: Tailscale's WireGuard tunnel
  encrypts the traffic, and a certificate for a private address adds nothing. iOS App Transport
  Security blocks plain HTTP by default, so `Info.plist` carries
  `NSAllowsLocalNetworking` only. It admits IP addresses and single-label
  hosts and leaves ATS on for dotted hostnames, which is why the URL must be
  the `100.x` address (or a short MagicDNS name), not `*.ts.net`.
- Pairing gives each phone its own token (kept in the Keychain) and lets one
  be removed; see "Pairing". Until `--require-pairing` is set, devices on the
  tailnet can still read and write the training log without a token.
- The coach chat reaches an agent on the computer, so it is closed to anything
  but a paired phone from the start.
- The older shared token (`--token-file`) still works and is typed into the
  app, which keeps it in `UserDefaults`. It does not open the coach.
- A pairing link opened on the phone points publishing at its server. iOS asks
  before a web page opens the app; only open links made on your own computer.

## Failure behaviour

Publishing is best-effort and never blocks or fails a workout, and the app
works fully offline. Each request times out after 5 seconds. A network error,
timeout, 5xx, 401/403, 408 or 429 stops the batch; the same documents are
retried on the next session end or manual publish. Any other 4xx rejects only
that document and the batch continues. Failures show as a one-line status
next to the button; nothing is thrown to callers.

## Relation to the weekly planner

The planner's rules name "Logged sessions and sets" as its only evidence and
leave open how sessions reach it. This is that path, sessions out: the agent
reads `SUMMARY.md`, `index.json` and the session files and derives every
counter (exposures, gaps, attendance) from them on each run. This channel is
one-way. The plan reaches the phone through "Week plans" and "Coach
workouts" above: files written on the laptop, which the server only reads.
