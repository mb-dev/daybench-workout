# Progress receiver

A small Python 3 server (standard library only) that stores the training log
the phone publishes, as plain files an agent can read. Wire contract and
security model: `docs/progress-publishing.md`.

## Run it

```
python3 scripts/progress/server.py --data-dir ~/workout-progress
```

| Flag | Default | |
| --- | --- | --- |
| `--data-dir` | `~/workout-progress` | where documents are stored |
| `--health-dir` | `~/health-data/apple-health` | where Apple Health summaries go; must be outside the data folder and any git repository |
| `--port` | `8787` | pick another if 8787 is taken |
| `--bind` | Tailscale IPv4 from `tailscale ip -4`, else `127.0.0.1` | never `0.0.0.0` unless you pass it |
| `--token-file` | none | file holding a shared token; when set, requests other than `/healthz` and pairing must send it or a paired phone's token |
| `--state-dir` | `~/.config/workout-progress` | hashes of pairing codes and phone tokens; never inside `--data-dir` |
| `--require-pairing` | off | answer only paired phones (and the shared token) |
| `--coach` | none | command that answers the app's coach chat |
| `--coach-timeout` | `900` | seconds one answer may take |

Create a token with `openssl rand -hex 24 > ~/.workout-progress-token` and
`chmod 600` it. Check it is up: `curl http://<bind-address>:8787/healthz`.

Tests: `python3 scripts/progress/test_server.py` and
`python3 scripts/progress/test_coach.py`.

## Keep it running (launchd)

Save as `~/Library/LaunchAgents/com.YOU.workout-progress.plist`, replacing
the `/path/to` and `YOU` placeholders, then start it. It restarts if it
stops and starts again at login.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.YOU.workout-progress</string>
    <key>ProgramArguments</key>
    <array>
        <string>/opt/homebrew/bin/python3</string>
        <string>/path/to/workout/scripts/progress/server.py</string>
        <string>--data-dir</string><string>/Users/YOU/workout-progress</string>
        <string>--bind</string><string>127.0.0.1</string>
        <string>--port</string><string>8791</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>10</integer>
    <key>StandardOutPath</key><string>/Users/YOU/Library/Logs/workout-progress.log</string>
    <key>StandardErrorPath</key><string>/Users/YOU/Library/Logs/workout-progress.log</string>
</dict>
</plist>
```

```
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.YOU.workout-progress.plist   # start
launchctl bootout   gui/$(id -u)/com.YOU.workout-progress                                # stop
curl http://127.0.0.1:8791/healthz                                                       # check
```

Bind to `127.0.0.1` when a Tailscale service fronts the receiver (next
section). Add `--token-file` to require a token.

## Reach it over Tailscale (service)

A Tailscale service gives the receiver its own tailnet name with HTTPS, so
the phone needs no IP address and iOS accepts the name.

1. In the Tailscale admin console, under Services, define `svc:workout`
   (HTTPS, port 443). The service does not exist on the tailnet, and gets no
   address, until it is defined there.
2. On the laptop, point the service at the receiver:

   ```
   tailscale serve --service=svc:workout --https=443 http://127.0.0.1:8791
   ```

   On macOS the CLI is `/Applications/Tailscale.app/Contents/MacOS/Tailscale`.
   The setting survives restarts.
3. If the console shows this machine as a host awaiting approval, approve
   it. Hosts whose tag is auto-approved for services skip this.
4. Check from any tailnet device: `curl https://workout.<tailnet>.ts.net/healthz`.

`tailscale serve status` lists the service. To remove it:
`tailscale serve clear svc:workout`.

Without a service, plain HTTP to the laptop's `100.x.y.z` address also
works: run the receiver without `--bind` (it then listens on the Tailscale
address) and use `http://<tailscale-ip>:<port>`.

## Pair a phone

```
python3 scripts/progress/pair.py --url https://workout.<tailnet>.ts.net
```

`--url` is remembered, so later `pair.py` alone prints a new link. Open the
link on the phone and tap "Open Daybench"; or open it on the computer and point
the iPhone camera (or Progress, Computer and coach, "Scan the code") at the QR code. A
link works once, for ten minutes. `pair.py --list` and `pair.py --remove <id>`
manage phones. Give `pair.py` the server's `--state-dir` if it has its own.

## Connect a coach

Add to the server's arguments one of:

```
--coach "/opt/homebrew/bin/python3 /path/to/workout/integrations/orca.py --bot workout --chat Coach"
--coach "/opt/homebrew/bin/python3 /path/to/workout/integrations/claude.py"
```

`orca.py` needs Orca running and that chat open; it finds `orca` on the PATH or
in `/Applications/Orca.app`. `claude.py` needs `claude` signed in (`--claude`
for its path, `--model` to choose one). What each is sent and may do:
`docs/progress-publishing.md`, "Coach chat". In the plist:

```xml
<string>--coach</string><string>/opt/homebrew/bin/python3 /path/to/workout/integrations/orca.py --bot workout --chat Coach</string>
```

## Switch pairing on

1. Start the server from this version with `--coach` (restart the launchd job:
   `launchctl bootout …` then `bootstrap …`). The phone's existing publishing
   keeps working.
2. Install the app build that has pairing.
3. Run `pair.py --url …` and open the link on the phone. Progress, Computer
   and coach then says "Connected to …" and Home shows the coach button.
4. Once every phone that publishes is paired, add `--require-pairing` and
   restart.

## On the phone

Progress tab, Computer and coach, "Enter by hand" (pairing fills these in):

- URL: `https://workout.<tailnet>.ts.net` with the service above, or
  `http://<tailscale-ip>:<port>` without it. A dotted name over plain HTTP
  is blocked by iOS transport security; dotted names need HTTPS.
- Token: the contents of the token file, if the receiver was started with
  one.
- "Send now" asks the server what it has and sends the rest. Sessions also
  publish by themselves when they end. A data folder that was wiped gets
  everything again the same way; "Send everything again" does it whatever the
  server has.

## The athlete

The app holds no one's program. `{data-dir}/athlete.json` says which programs
run from which day, in which unit and at which usual gym; the programs and any
private exercise pack are in `{data-dir}/definitions/`, the gyms in
`{data-dir}/gyms/`. All of it is read on every request. See
[docs/progress-publishing.md](../../docs/progress-publishing.md#the-athlete-file-both-ways).

## Gyms

`{data-dir}/gyms/<id>.json` is one gym, offered to paired phones and replaced
by their later edits; earlier versions are in `gyms/history/`. See
[docs/progress-publishing.md](../../docs/progress-publishing.md#gyms-both-ways).
When editing one by hand, set `updatedAt` to now, or the phone's copy stays.

## Offer definitions to the phone

The receiver also serves program and exercise-pack files, read-only
(`GET /v1/definitions`, `GET /v1/definitions/{programs|packs}/{id}`, same
token as everything else). Put them in place with:

```
python3 scripts/progress/offer-definitions.py                 # default --data-dir ~/workout-progress
python3 scripts/progress/offer-definitions.py --data-dir ~/elsewhere
```

It copies `content/programs/*.json` and `content/packs/*.json` into
`{data-dir}/definitions/programs` and `.../packs`. Every file is checked
first (right `kind`, safe `id`, dotted-number `version`, absent means "1") and
a bad one stops the run with nothing copied. An offered file is replaced only
by an equal or higher `version` unless you pass `--allow-downgrade`. The
server reads the folder on every request, so no restart is needed.

The phone downloads a definition only when its `version` is higher than the one
it has active, so bump `version` in the file (`"1.1"` to `"1.2"`) before
offering an edit. Files you delete from the repo stay offered until you
delete them under `definitions/` by hand. A file with `"since": 2` is offered
only to apps that understand it, so an older install keeps working.

## Coach workouts

Put one JSON file per date in `{data-dir}/workouts/`, named `<id>.json`, and
the phone picks it up on its next check. Format and checks:
`docs/progress-publishing.md`, "Coach workouts".

## Apple Health

The phone can also send daily Apple Health summaries, one file per month, to
`{health-dir}/daily/YYYY-MM.json`. Format: `docs/progress-publishing.md`,
"Apple Health daily summaries".

- Nothing is created until the phone sends the first month. Folders the
  server creates are 0700 and files 0600; existing folders keep their
  permissions, and nothing else in them is touched.
- The files cannot be read over the network and appear in no index, summary
  or log line.
- If the health folder is inside the data folder or a git repository, the
  server says so in its log and answers health uploads with 503. Workouts are
  published as usual.
- After deleting these files, tap "Send everything again" on the phone.

On the phone: Progress, Computer and coach, set the address, then turn on "Send Apple
Health to my computer". Choose the topics to allow, and on the next page "All
Recorded Data and Future Data"; "Past 30 Days" sends no older history.

## What lands where

```
{data-dir}/sessions/{id}.json    one closed session each: plan, sets, targets
{data-dir}/cardio/{id}.json      standalone cardio logs
{data-dir}/bodyweight/{id}.json  body-weight entries
{data-dir}/removed/              what the person deleted on the phone, kept aside; not training
{data-dir}/index.json            every stored document: kind, id, sha256, date, dayID, programID
{data-dir}/SUMMARY.md            sessions by date, newest first
{data-dir}/definitions/programs/  program files offered to the phone (offer-definitions.py)
{data-dir}/definitions/packs/     exercise-pack files offered to the phone
{data-dir}/athlete.json           programs and start days, unit, usual gym
{data-dir}/gyms/                  one file per place to train
{data-dir}/coach/                the coach chat, and what the integrations remember
{health-dir}/daily/YYYY-MM.json   Apple Health, one entry per day
```

## How an agent should read it

1. Read `SUMMARY.md` for the overview, or `index.json` for a machine list.
2. Open `sessions/{id}.json` for detail. A session is self-contained:
   `planItems` is what was prescribed, `sets` is what was logged (each set
   names its `plannedItemID` and `slotID`), `targets` are the loads shown at
   the start. Sets with `slotID: null` could not be joined to the plan. A
   session with `standsInForDayID` was a planned substitute (for example a home
   session): `dayID` is what was run, `standsInForDayID` is the scheduled day it
   counts as.
3. Treat only these files as evidence of what happened. Dates are UTC
   (`...Z`); convert to the owner's zone before deciding which calendar day
   or week a session belongs to.
4. Never write into this folder. A document is replaced or
   removed only by the phone. Leave `removed/` out: the person took those back.
