# The Athlete Walk — pre-deploy gate protocol

Before any deploy to the owner's phone, the principal engineer drives
the app in the simulator the way the athlete will use it that day. Not
suites, not screenshots of cells — the actual flow, tapped through by
hand. Suites prove intent was implemented; the walk proves the day
works. This gate exists because a session once shipped with 253 tests
green while the core loop was unusable at the gym.

Run on the iPhone simulator with a seeded fixture day matching the
owner's NEXT real day (strength / mobility / ride — check the week).

## Strength day walk

1. Launch → Home. Today card correct (day name, exercise list, Start +
   Configure visible, labels legible — dark label on chalk CTA).
2. Configure → per-slot picker opens; only real work slots listed (no
   ramp row); options show descriptions/videos; a swap sticks; back.
3. Start → Session tab. Continuous round numbering ("Round 1 · Ramp
   ~50%" …). Announcements fire on entry.
4. Ramp rounds: every station row has the load pill prefilled with the
   computed warmup load; edit one weight (digit-wise backspace down to
   "–" and re-type); ✓ each station; no-load stations have no pill.
5. Work rounds: enter a DIFFERENT weight per round on at least one
   station across two rounds; verify the other rounds' rows do not
   change (values or check state). ✓ all stations of the round —
   REST AUTO-STARTS with no extra tap.
6. During rest: countdown speaks; limbering stretch row shows the ▶ —
   tap it, per-side countdown runs both sides; exercise name still
   navigates to its page; rest ends → next round is current with
   clean entry state.
7. Partial-round path once: leave one station unconfirmed, use the
   end-round control (bottom of the current round's rows).
8. Finish → summary renders (no crash), totals match what was logged;
   session appears in Progress set history grouped correctly.
9. Kill the app mid-session once (before Finish on a second run):
   relaunch → resume offer → Resume restores position; Start Over
   finalizes logged work as a partial.

## Mobility / cardio day walk (when next day is Tue/Thu/Sat/Sun)

1. Start → first block announces; ▶ runs the tempo/phase timer;
   per-side drills count both sides; measurements prompt at the right
   blocks; steady blocks show HR zone (synthetic HR env var) and tick.
2. Finish → summary → history.

## Always, on every walk

- Rotate one thing at random beyond the script (a swap, an edit on a
  historical row, a navigation loop) — the script is the floor, not
  the ceiling.
- Any friction the athlete would feel is a finding: file it or fix it
  before deploy. "Tests pass" never overrides "the walk felt wrong."
