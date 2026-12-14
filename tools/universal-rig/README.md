# SwipeTennis Rig Lab

Rig Lab is a separate iPhone simulator app. It stages a temporary copy of
SwipeTennis and uses the game's RealityKit renderer, animation solver, grip,
facial controls, garment fitting and normal transformation. It does not modify
the shipping project, accept its deep links or share its app container.

## What to compare

- **Front** and **Turn** show six synthetic identities under studio lighting.
  **Base M** and **Base F** show the original two source bodies. **Raul** and
  **Sara** use the original custom models as visual benchmarks.
- **Shape** gives all three players in each group the base kit, complexion and
  hair color. The fitted body, facial proportions, hair silhouette and height
  stay in place. The benchmark models keep their own materials.
- **Stance** and **Warmup** show racket placement, handedness, weight shift,
  a forehand and a volley. The capture pass holds a repeatable frame, while a
  regular launch animates Warmup.

The two bases share 240 joint paths with different bind
positions. The male asset has two additional clothing hem controls. Each profile in `Rig.swift` has a wardrobe slot and surface offsets
in millimetres. The loader picks the source mesh by base and caches it by
identity. Deformation spans skin, clothing and facial parts, leaving the grip,
footwear and underlying joint hierarchy intact. Playing height comes from
the wardrobe slot's roster metadata. For a new shape, change the measurements
in a profile and rebuild. The six other players' original USDZ files are
excluded when staging. Ilan is packaged for Raul's existing movement solver.

The inputs are authored presets. This prototype doesn't recover an identity
from a photo, resize individual limb bones or change the competitive game.
The two source bodies still have their own recognizable features.

## Run on the Mac mini

Use Xcode with the iOS 27 simulator runtime. Start from this repository's root.
Choose an unused, stopped iPhone simulator. Run the Mac's storage check and
keep the job marker until the review is finished.

```bash
/usr/bin/python3 "/Users/rahulthakur/Library/Application Support/Codex Storage/storage.py" --reserve-gb 5
job=$(mktemp -d /private/tmp/codex-scratch-501/job.XXXXXXXX)
touch "$job/.keep"
work=$(TMPDIR="$job/" python3 tools/universal-rig/stage.py)
TMPDIR="$job/" xcodebuild -project "$work/SwipeTennis.xcodeproj" \
  -scheme SwipeTennis -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$job/dd" ARCHS=arm64 PRODUCT_BUNDLE_IDENTIFIER=com.swipetennis.riglab \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGN_ENTITLEMENTS='' build
app="$job/dd/Build/Products/Debug-iphonesimulator/SwipeTennis.app"
xcrun simctl list devices
# Set UDID to the selected simulator identifier.
TMPDIR="$job/" bash tools/universal-rig/capture.sh "$UDID" "$app" "$job/screens"
```

The capture script installs Rig Lab, waits for a rendered frame for each
selection, captures 50 native screenshots, and shuts down only its own test
device. Reopen Rig Lab from that simulator's Home Screen for manual review.
Afterward shut down the test simulator, verify its state with
`xcrun simctl list devices booted`, save the desired screenshots outside the
job, and remove the disposable job and its marker.
