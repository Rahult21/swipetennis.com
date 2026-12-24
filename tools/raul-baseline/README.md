# Raúl visual baseline

Build 352 adds an opt-in Debug capture. Regular launches use the normal home screen.
No selection or wardrobe change is required. The reference pair is Raúl and Sara
in tour kits. Render the same pair for each comparison. The run bypasses home
navigation, voice playback, account sync and match results.

Use a signed Debug build from the verified GitHub revision. With an unlocked,
paired phone upright on Wi-Fi, run the following from the repository root.
Replace DEVICE with the device identifier. Finish any active match first.

```sh
python3 tools/raul-baseline/capture.py DEVICE ~/Documents/SwipeReview "$(plutil -extract CFBundleVersion raw apple/SwipeTennis/Info.plist)" "$(git rev-parse HEAD)"
```

Keep the app in the foreground. Tap the court repeatedly during both timed
sections. The script launches a one-time UUID session, retrieves its own
Library/Caches folder and relaunches normally after validation. If interrupted,
reopen the app normally and run again. Nothing is uploaded. Keep the PNGs and
report outside Git. An empty touch sample array means no input measurement.

## Review protocol

Build 354 retains the original 129 views and adds 56. In each venue compare
the player and far-side bot serves at six times with the same stroke camera
for recorded and replay poses. Four more frames show the approach and exit.
Check continuous motion separately with a screen recording.

The 185 PNGs are scripted RealityKit surface captures without controls. Keep
these separate from actual gameplay screenshots, screen recordings and
offline mesh renders. Compare identical device, OS, screen orientation, build
configuration and image name. Inspect both framing and contact before accepting
a difference. Preserve the first report as the baseline.

- Lobby interview and taps, one kit detail, four face angles and 24 views at 15° intervals.
- Harbor Glass and Midnight Pier each include 28 live pose samples, four grip
  details, 12 replay samples and five greeting frames. Numeric shot suffixes
  count 120 Hz ticks from impact. Live samples use the game camera with a
  scripted hip track and no movement guides. Replay samples use the stroke camera.
- For each venue the display callback plays recorded frames for 17 seconds
  with the first second excluded from interval statistics. Compare p95 interval,
  missed 16.67 ms budgets, peak sampled physical footprint and thermal state.
  Touch samples measure touch release through the next CPU draw submission.
  The probe excludes screenshot encoding. It does not measure GPU presentation,
  full gameplay costs, real swipe processing or touch-to-photon latency.

Also record normal gameplay manually on both phones. Check lobby speech,
Avatar Select rotation, serve landing, both wings, recovery, a slow replay
and the entire handshake. Check saved selection and match resume after relaunch.
Use real matches to verify responsiveness and sustained frame pacing before
approving any visual upgrade. No backend or second player is needed for this pass.

## Release 9B · all eight players

Build 378 adds an autograph view to the previous 185 views. To compare Sara on
two builds, run the same command on each installed build with its own revision.

```sh
python3 tools/raul-baseline/capture.py DEVICE ~/Documents/SwipeReview 378 "$(git rev-parse HEAD)" --player Sara
```

Choose Raul (the default), Nico, Remy, Luca, Sara, Mara, Tessa or Bea.
Each run captures one athlete in the tour kit. Men face Sara and women face
Raúl. The chosen player also serves from the far side. The report identifies
both players. The validator rejects a wrong pairing and older builds accept
only Raul. A failed model import stops the comparison. The grip detail follows
the playing hand and equipped racket. The locker uses the production pose
with a scripted orbit even for players whose Face tab has a fixed lens.

For timing comparisons use matching devices, OS, build configuration and
subject. Retain both reports and record actual gameplay separately. This
debug path does not change the selected avatar, saved outfit or Cup identity.
