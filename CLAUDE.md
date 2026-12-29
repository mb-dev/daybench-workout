# Workout App Agent Notes

A strength, cardio, mobility training app for iPhone and Apple Watch.

- The app is still in development.
- Treat the fixed strength + mobility + cardio schedule as the program goal: it can drive upcoming/planned views, but it is not proof that anything happened.
- Treat actual workout sessions started on specific dates as the source of truth for history, progress, streaks, and "this week" counts. Never infer completed work from the fixed schedule alone.
- Program design sources, the developer's own gym and other personal notes are in `CLAUDE.local.md`, which is not in git. Read it when it is there.
- Aims for any program: giant sets that keep a session short, mobility work that doubles as strength accessories, rotating accessories and weak spots, and little walking between stations.

After completing a change, deploy to my phone:
```
python3 scripts/deploy.py --skip-xcodegen
```