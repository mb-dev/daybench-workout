# Daybench Workout

Daybench Workout is a strength, cardio and mobility training app for iPhone and
Apple Watch, for people who train from a written program and want the program to be theirs:
plain JSON files they can read, change and review, on their own computer, with
an AI coach if they want one.

The app is in development. It works day to day, but screens, file formats and
behaviour still change, and there is no App Store release: you build it
yourself.

<table>
  <tr>
    <td width="33%"><img src="docs/screenshots/readme/today.png" alt="Home screen with today's push session, the week so far and strength patterns"></td>
    <td width="33%"><img src="docs/screenshots/readme/session.png" alt="A strength session part-way through: two bench press sets logged, the third with its target, plates and last result"></td>
    <td width="33%"><img src="docs/screenshots/readme/complete.png" alt="Summary of a finished workout: time, sets, targets achieved and improvements"></td>
  </tr>
  <tr>
    <td align="center"><em>Today</em></td>
    <td align="center"><em>Logging a session</em></td>
    <td align="center"><em>What you just did</em></td>
  </tr>
  <tr>
    <td width="33%"><img src="docs/screenshots/readme/program.png" alt="Program screen with the week of the cycle, the weekly schedule and the changes ahead"></td>
    <td width="33%"><img src="docs/screenshots/readme/progress.png" alt="Progress screen with strength and cardio trends and the week's sessions"></td>
    <td width="33%"><img src="docs/screenshots/readme/gym.png" alt="A gym with its sections and machines"></td>
  </tr>
  <tr>
    <td align="center"><em>The program</em></td>
    <td align="center"><em>Progress</em></td>
    <td align="center"><em>Your gym</em></td>
  </tr>
  <tr>
    <td width="33%"><img src="docs/screenshots/readme/coach.png" alt="Coach chat with a short exchange about shortening today's session"></td>
    <td width="33%"><img src="docs/screenshots/readme/welcome.png" alt="First screen with three choices: a ready-made program, your computer, or sample data"></td>
    <td></td>
  </tr>
  <tr>
    <td align="center"><em>Coach chat</em></td>
    <td align="center"><em>The first screen</em></td>
    <td></td>
  </tr>
</table>

All pictures show made-up data.

## Try it in the simulator

You need a Mac with Xcode 16 or newer (last checked with Xcode 27.3) and an
iOS 18 or newer iPhone simulator. No Apple Developer account is needed.

```bash
git clone https://github.com/mb-dev/daybench-workout.git
cd daybench-workout
open WorkoutApp/WorkoutApp.xcodeproj
```

Choose the **WorkoutApp** scheme and an iPhone simulator, then press Run. Or
from a terminal, with a simulator booted:

```bash
xcodebuild build -project WorkoutApp/WorkoutApp.xcodeproj -scheme WorkoutApp \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/workout-build
xcrun simctl install booted /tmp/workout-build/Build/Products/Debug-iphonesimulator/WorkoutApp.app
xcrun simctl launch booted com.moshechen.workoutapp.WorkoutApp
```

The first screen has three choices: **Start a ready-made program** (push, pull,
legs, with a gym to edit and a general exercise library), **Connect my computer**,
and **Look around with sample data**, which fills every tab with made-up history
until you tap **Leave**. On the Home Screen the app is labelled "Daybench".

### Add your computer and a coach

On your own phone, follow [Connect your computer](docs/connect-your-computer.md),
which assumes nothing. This is the short way for the simulator.

The server is Python 3 (3.9 or newer) with no packages to install. To try it
with the simulator, using a throwaway data folder:

```bash
python3 scripts/progress/server.py --bind 127.0.0.1 \
  --data-dir /tmp/workout-demo --state-dir /tmp/workout-demo-state \
  --coach "python3 $PWD/integrations/claude.py"
```

Leave `--coach` out if you do not have [Claude Code](https://claude.com/claude-code)
signed in. In a second terminal, make a pairing link and open it in the
simulator:

```bash
python3 scripts/progress/pair.py --state-dir /tmp/workout-demo-state --url http://127.0.0.1:8787
xcrun simctl openurl booted '<the link it printed>'
```

Tap **Open Daybench** on the page, then **Open**; or paste the link on the first
screen under **Connect my computer**. Sessions you finish now appear as files in
`/tmp/workout-demo`, and with a coach a speech bubble appears on Home.

## Have your AI write your program

[`skills/workout-program`](skills/workout-program/SKILL.md) is a skill for your
own AI agent. You say what you want in plain words ("three days, 40 minutes,
dumbbells and a bench"); it asks a few questions, writes the program, shows you
the week, and publishes it to your phone once you agree. It also sets up the
server on your Mac and pairs the phone, telling you what it will change and how to
undo it, and later handles a hotel week, a swapped exercise or an extra day.
Your files and your training stay on your own computer.

Clone the repository, then link the skill where your agent looks for it:

```bash
git clone https://github.com/mb-dev/daybench-workout.git ~/daybench-workout

# Claude Code
mkdir -p ~/.claude/skills
ln -s ~/daybench-workout/skills/workout-program ~/.claude/skills/workout-program

# Codex
mkdir -p ~/.agents/skills
ln -s ~/daybench-workout/skills/workout-program ~/.agents/skills/workout-program
```

[Orca](https://orca.dev) runs those agents, so it needs the link for the one you
use there and nothing else; its Skills page lists it. Start a new chat and ask for a training program, or name
the skill: `/workout-program` in Claude Code, `$workout-program` in Codex. `git
pull` in the clone updates it; deleting the link removes it. Where each agent
looks: [Claude Code](https://code.claude.com/docs/en/skills),
[Codex](https://developers.openai.com/codex/skills),
[Orca](https://orca.dev/docs/cli/skills).

A phone needs the app first: see [On your own phone](#on-your-own-phone).

## How it works

### Programs are files

```text
content/
├── gyms/        # places to train: sections, machines and weight racks
├── packs/       # exercises: tracking fields, cues and equipment
└── programs/    # schedules, sessions, rotations, waves and progression text
```

[`content/`](content) holds what ships with the app. Your own programs,
exercises and gyms stay on your computer, in the server's data folder
(`~/workout-progress` unless you say otherwise), and the paired phone fetches
them from there. An `athlete.json` in that folder says which program runs from
which day. The app checks a whole set of files before using any of it, so one
bad file cannot leave you with half a program. See
[the athlete file](docs/progress-publishing.md#the-athlete-file-both-ways) and
[offering definitions](docs/progress-publishing.md#definitions-laptop-to-phone).

A program sets the schedule, the exercises a slot rotates through, sets and reps
for each wave, and deload and test weeks. Targets are computed from what you
logged: earn the reps inside the range, then add load. The schedule is a goal,
not a record; history, streaks and progress come only from sessions you
actually did.

The programs this was built for aim at short sessions from giant sets, mobility
work that doubles as accessory strength work, rotating accessories, and little
walking between stations. Planning them with an AI and reviewing what it
proposes is part of how it is meant to be used.

### Gyms

A gym lists its sections, machines (with their weight stacks and the exercises
done on them), and dumbbell, plate and other racks. The app uses it to offer
weights you can actually load and exercises you have the equipment for. Edit
gyms under Settings (the person symbol on Home), or as files on the computer; see
[gyms](docs/progress-publishing.md#gyms-both-ways).

### Your computer

[`scripts/progress/server.py`](scripts/progress/server.py) keeps your training
log as plain JSON files and offers programs, gyms, week plans and workouts to
the phone. Each phone is paired with a link that works once. To reach the server
from a real phone it has to be on HTTPS, for example as a
[Tailscale](https://tailscale.com) service; the
[server guide](scripts/progress/README.md) shows how to set that up and keep it
running.

### Coach

- **Coach workouts.** A dated file that adjusts or replaces one day's session.
  Your own swaps still win over it. See
  [coach workouts](docs/progress-publishing.md#coach-workouts-laptop-to-phone).
- **Week plans.** Notes, days off, moved days and exercise picks for one week.
  See [week plans](docs/progress-publishing.md#week-plans-laptop-to-phone).
- **Coach chat.** Messages from the app go to a command on your computer. Two
  are included: [`integrations/claude.py`](integrations/claude.py) runs Claude
  Code with access to your data folder, and
  [`integrations/orca.py`](integrations/orca.py) sends them to a chat in Orca.
  See [coach chat](docs/progress-publishing.md#coach-chat).

### Apple Health

Off until you turn it on: the phone can send your computer one file per month
of daily summaries (sleep, resting heart rate, variability, steps, exercise,
energy, VO2 max and body weight). They go to `~/health-data/apple-health`,
apart from the training log. See
[daily summaries](docs/progress-publishing.md#apple-health-daily-summaries-phone-to-laptop).

### Apple Watch

The Watch app runs the HealthKit workout, sends live heart rate to the phone,
shows the current sets (it does not log them), and taps out tempo and timer
cues. The phone holds the history.

## On your own phone

This takes a paid Apple Developer account, because the app uses App Group
and HealthKit capabilities. You need iOS 18 and, for the Watch app,
watchOS 11.

1. Replace `com.moshechen.workoutapp` with an identifier of your own everywhere
   it appears (`grep -rl com.moshechen.workoutapp WorkoutApp WorkoutCore scripts`),
   then run `xcodegen generate` in `WorkoutApp/`
   ([XcodeGen](https://github.com/yonaskolb/XcodeGen)).
2. Copy [`scripts/local.xcconfig.example`](scripts/local.xcconfig.example) to
   `scripts/local.xcconfig` or `~/.config/workout-app/local.xcconfig` and fill
   in your team and device IDs.
3. Install with `python3 scripts/deploy.py --skip-testflight`. Without that
   flag it also uploads the build to TestFlight, which needs an App Store
   Connect API key and distribution profiles.

## Development

| Path | What is there |
| --- | --- |
| [`WorkoutCore/`](WorkoutCore) | Swift package: file formats, programs, progression, the session engine and tests |
| [`WorkoutApp/`](WorkoutApp) | iPhone app, Watch app, widgets and the Design Wall |
| [`scripts/`](scripts) | Server, deploy, release, lint and simulator tools |
| [`integrations/`](integrations) | Coach chat commands |
| [`skills/`](skills) | Skill for an AI agent that writes and publishes a program |
| [`android/`](android) | Partial Android port; it lags behind the iPhone app |
| [`docs/`](docs) | [Phone and computer protocol](docs/progress-publishing.md), [design decisions](docs/design-decisions.md) and other notes |

```bash
cd WorkoutCore && swift test               # core and session tests
python3 scripts/progress/test_server.py    # server tests
python3 scripts/progress/test_coach.py
python3 scripts/tests/test_workout_program_skill.py
scripts/lint.sh                            # needs SwiftLint
SIM_UDID=<simulator id> scripts/readme-screenshots.sh   # the pictures above
SIM_UDID=<simulator id> scripts/store-screenshots.sh    # App Store pictures
```

## Privacy and support

[What the app keeps and sends](PRIVACY.md), and [where to get help](SUPPORT.md).

## Licence

[MIT](LICENSE). Third-party material and its notices are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
