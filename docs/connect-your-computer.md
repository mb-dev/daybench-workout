# Connect your computer

You do not need this to train: **Start a ready-made program** in the app works
by itself. Connect a computer if you want a program of your own, your training
log as files you keep, or an AI coach.

**What you need:** a Mac that stays on, your iPhone, and about 20 minutes. You
copy a few commands into Terminal. There is no installer yet. A small program
from this repository then runs on your Mac, and only your own devices can reach
it.

## 1. Put your Mac and your iPhone on the same private network

Daybench uses [Tailscale](https://tailscale.com/download) for this. It is free
for personal use and links your own devices, also when you are at the gym.

1. Install Tailscale on the Mac and sign in.
2. Install Tailscale on the iPhone and sign in with **the same account**.

## 2. Get the files

Open **Terminal** on the Mac (press ⌘ and Space, type `Terminal`, press Return).
Copy this line into it and press Return:

```bash
git clone https://github.com/mb-dev/daybench-workout.git ~/daybench-workout
```

If the Mac asks to install the "command line developer tools", choose
**Install**, wait until it is done, and run the line again.

## 3. Start it

```bash
cd ~/daybench-workout
python3 skills/workout-program/scripts/server_job.py --write
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.daybench-workout.plist
```

The second line prints a lot of text. That is normal; you need its last part in
step 4. From now on this starts by itself when you sign in to the Mac.

Check that it runs:

```bash
curl http://127.0.0.1:8787/healthz
```

You should see `{"ok": true}`. If you see "Could not connect", wait five seconds and try
again.

## 4. Let your iPhone reach it

Near the end of the text from step 3 there is a line under **Offer it to your own
devices**. It looks like this one. Copy yours and run it:

```bash
tailscale serve --bg --https=443 http://127.0.0.1:8787
```

The first time, Tailscale may show a link. Open it and allow HTTPS, then run the
line again. If Terminal says it does not know `tailscale`, write
`/Applications/Tailscale.app/Contents/MacOS/Tailscale` in its place.

This does not put anything on the public internet. Only devices signed in to your
Tailscale account can open it.

## 5. Connect the iPhone

The last line of the text from step 3, under **Pairing link**, looks like this.
Copy yours and run it:

```bash
python3 ~/daybench-workout/scripts/progress/pair.py --url https://your-mac.your-network.ts.net
```

It prints a link. Hold ⌘ and click it: the Mac shows a code.

On the iPhone, open Daybench. On the first screen tap **Connect my computer**,
then **Scan the code**. If you already train with the app, go to **Progress**,
then **Computer and coach**.

The code works once, for ten minutes. Run the line again for a new one. Do not
send the link to anyone: whoever opens it connects their phone to your Mac.

When the phone says **Connected**, run this so that the Mac answers nobody else:

```bash
cd ~/daybench-workout
python3 skills/workout-program/scripts/server_job.py --require-pairing --write
launchctl bootout gui/$(id -u)/local.daybench-workout
sleep 2
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.daybench-workout.plist
```

## 6. Get a program

Connecting does not make a program. You can keep training on the ready-made one;
your finished workouts are now also saved on the Mac, in the folder
`workout-progress` in your home folder.

For a program of your own, let your AI write it:
[Have your AI write your program](../README.md#have-your-ai-write-your-program).
It appears on the phone when you open the app.

A coach that answers in the app is optional too. See
[Connect a coach](../skills/workout-program/references/setup.md#connect-a-coach).

## If something does not work

- **The phone says it cannot reach your computer.** Is the Mac on and awake? Is
  Tailscale on, on both, with the same account?
- **The link was already used or is too old.** Make a new one with the line from
  step 5.
- **`Bootstrap failed`** in step 3 means it is already running. Run
  `launchctl bootout gui/$(id -u)/local.daybench-workout`, wait two seconds, and
  run the `bootstrap` line again.
- **Something else.** [Open an issue](https://github.com/mb-dev/daybench-workout/issues).
  Issues are public, so leave out your links and your training.

## Stop and remove it

On the phone: **Progress**, **Computer and coach**, **Disconnect**. Your training
stays on the phone. On the Mac:

```bash
launchctl bootout gui/$(id -u)/local.daybench-workout
rm ~/Library/LaunchAgents/local.daybench-workout.plist
tailscale serve --https=443 off
```

Your training log stays in `~/workout-progress` until you delete that folder.
