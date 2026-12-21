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
