# Raul footwork comparison

Simulator-only review of the rigged Raul asset. The production roster, launch
flow and match logic are unchanged. The preview takes the solved hips, knees,
ankles and sole contact from the selected reference athlete and retargets the
pose to Raul. It still depends on the reference athlete being loaded.

From this directory, with a booted iPhone simulator and Xcode selected, run

```sh
work=$(python3 stage.py)
bundle=com.swipetennis.raulpreview
xcodebuild -project "$work/SwipeTennis.xcodeproj" -scheme SwipeTennis -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/Derived" \
  PRODUCT_BUNDLE_IDENTIFIER="$bundle" ENABLE_DEBUG_DYLIB=NO CODE_SIGN_ENTITLEMENTS='' build
xcrun simctl install booted "$work/Derived/Build/Products/Debug-iphonesimulator/SwipeTennis.app"
xcrun simctl launch --terminate-running-process booted "$bundle" -full
docs="$(xcrun simctl get_app_container booted "$bundle" data)/Documents"
```

Wait for the last line of `$docs/report.txt` to read `DONE 323`, then run
`python3 verify_motion.py "$docs/report.txt"`. Use `-test` instead for 36
Nico checkpoints. Save each report before launching the next run.

The full capture pairs Raul (r) and Ilan (i) JPEGs by frame number at 20 fps.
The quick capture pairs Raul (j) and Nico (n). Forward and lateral drills use
scripted destinations with the game footwork update. The other sequences
use shot demonstrations. Each sample records frame, drill, 120 Hz tick,
right hip X/Z, then reference flexion, Raul flexion, ankle XYZ and reference
sole clearance for each leg, right first. Angles are in degrees and distances
in metres. Compare the renders as well as the joint measurements.
