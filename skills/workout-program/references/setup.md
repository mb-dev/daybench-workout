# Set up the computer and the phone

Do this once. Tell the person the whole list first, in plain words:

1. A small server starts when they log in to this Mac. It listens on this
   computer only.
2. Tailscale offers it, over HTTPS, to their own devices and no one else's.
3. Their phone is paired with a link that works once.
4. After that, the server answers only paired phones.

Get a yes for the list, and give the undo with each step. If they only want to
try it, use the [simulator](../../../README.md#try-it-in-the-simulator) instead
and skip steps 1 and 2.

## Before you start

- **The app is on the phone.** There is no App Store version: they build it with
  Xcode and a paid Apple Developer account
  ([README](../../../README.md#on-your-own-phone)). Without it, stop here and say so.
- **Tailscale** is installed and signed in, with the same account, on this Mac
  and on the phone (<https://tailscale.com/download>).
- The clone and the data folder are not in Desktop, Documents, Downloads or iCloud.

## 1. See the plan

```
python3 skills/workout-program/scripts/server_job.py
```

This changes nothing. It prints the launchd file, every command below with the
right names filled in, and the command that undoes each. It chooses an HTTPS
port that Tailscale does not use yet. Port 8787 taken on this Mac? Add
`--port <other>`, here and every time later. What the server's own options mean is in the
[server guide](../../../scripts/progress/README.md).

If `launchctl list | grep workout` shows a server that is already running, use it;
do not start a second one on the same data folder.

## 2. Start at login

```
python3 skills/workout-program/scripts/server_job.py --write
```

writes that one file. Run the `launchctl bootstrap` command it prints, then the
`curl`, which must answer. macOS may say that a background item was added; that
is this. If `bootstrap` fails right after a `bootout`, wait a few seconds and run
it again. Problems are in `~/Library/Logs/daybench-workout.log`.

## 3. Offer it over HTTPS

Run the printed `tailscale serve` command. The first time, Tailscale may print a
link to turn on HTTPS certificates for their network; they open it and agree,
then run the command again. Check from this Mac: `curl <address>/healthz`.

Never run `tailscale serve reset`; it removes everything Tailscale serves on this
Mac. Never use `tailscale funnel`; it opens the server to the whole internet.

## 4. Pair the phone

Run the printed `pair.py` command. It prints a link that works once, for ten
minutes. Open it on this Mac (`open <link>`) and have them point the iPhone camera
at the QR code, or send themselves the link, then tap **Open Daybench**. The link
is a key: show it to them only.

`python3 scripts/progress/pair.py --list` must now show the phone. To undo:
`pair.py --remove <id>`.

## 5. Answer only paired phones

Once `--list` shows every phone they use:

```
python3 skills/workout-program/scripts/server_job.py --require-pairing --write
```

Then run the printed `bootout` and `bootstrap` commands, so the server starts
again with the new setting. Check that it took:
`curl -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8787/v1/index` answers
401. To undo, write the file without the option and start it again.

The file is written anew each time, so repeat every option that should stay
(`--port`, `--require-pairing`, `--coach`).

## Connect a coach

Only if they want it. A speech bubble appears in the app, and messages there go to
an agent on this Mac, which can read their training folder and change coming
days. [What each may do](../../../docs/progress-publishing.md#coach-chat).

- **Claude Code**, signed in: `server_job.py --require-pairing --coach claude --write`.
  Messages count toward their Claude usage.
- **Orca**, running, with a chat open for it:
  `server_job.py --require-pairing --coach orca --bot <bot> --chat <chat> --write`.

Start the server again as in step 5, then have them send "What is my next
workout?" from the app. To undo, write the file without `--coach`.

## When it does not appear

The phone asks when the app opens or comes back to the front. The Mac has to be
awake and logged in; the phone keeps what it already has.

1. `curl http://127.0.0.1:8787/healthz` on the Mac, then `curl <address>/healthz`.
2. Tailscale is on, on the phone.
3. The phone is in `pair.py --list`, and Settings, Computer and coach in the app says
   "Connected". `--list` is what counts: a phone that is not in it needs a new link.
4. Settings, Computer and coach, **Check for a new program** shows why a file was refused.
5. The program's start date has come, and an edited program has a higher version.

## Remove everything

Run the two undo commands from step 1, and `pair.py --remove <id>` for each phone.
The training log stays in the data folder; deleting that is their decision.
