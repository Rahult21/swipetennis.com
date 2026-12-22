#!/bin/bash
# Run with --check for local preflight or --upload to send the latest published iOS app.
set -euo pipefail
umask 077

fail() { printf 'SwipeTennis: %s\n' "$*" >&2; exit 1; }
[[ $# == 1 && ( $1 == --check || $1 == --upload ) ]] ||
  fail "Usage: bash tools/upload-testflight.sh --check | --upload"
mode=$1
cd "$(dirname "$0")/.."
team=A3KSBKJ4G9
bundle=com.swipetennis.app
case "$(git remote get-url origin)" in
  https://github.com/Rahult21/swipetennis.com.git|git@github.com:Rahult21/swipetennis.com.git) ;;
  *) fail "Unexpected Git origin. Run from the SwipeTennis repository." ;;
esac

fetch_main() {
  git fetch --no-tags origin refs/heads/main:refs/remotes/origin/main ||
    fail "Cannot verify GitHub main. Check your GitHub connection and retry."
}
if [[ $mode == --upload ]]; then fetch_main; fi
revision=$(git rev-parse --verify 'refs/remotes/origin/main^{commit}')
scratch=$(mktemp -d "${TMPDIR:-/tmp}/swipetennis-tf.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
git archive "$revision" apple | tar -x -C "$scratch"
project="$scratch/apple/SwipeTennis.xcodeproj"
info="$scratch/apple/SwipeTennis/Info.plist"
value() { /usr/bin/plutil -extract "$1" raw -o - "$2"; }
version=$(value CFBundleShortVersionString "$info")
build=$(value CFBundleVersion "$info")
[[ -n $version && $build =~ ^[0-9]+$ ]] || fail "Invalid app version or build."
printf 'SwipeTennis %s (%s)  %s\n' "$version" "$build" "$revision"
xcodebuild -version
/usr/bin/plutil -lint "$info" "$project/project.pbxproj"
[[ -f "$project/xcshareddata/xcschemes/SwipeTennis.xcscheme" ]] || fail "Missing shared scheme."

options="$scratch/ExportOptions.plist"
cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><false/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
/usr/bin/plutil -lint "$options"
if [[ $mode == --check ]]; then
  echo 'Local preflight passed using cached origin/main. No signing or upload attempted.'
  exit 0
fi

mkdir -p "$HOME/Library/Developer/Xcode/Archives/$(date +%F)"
output=$(mktemp -d "$HOME/Library/Developer/Xcode/Archives/$(date +%F)/SwipeTennis-$build.XXXXXXXX")
archive="$output/SwipeTennis.xcarchive"
echo "Archive and logs: $output"
xcodebuild archive -project "$project" -scheme SwipeTennis -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  -derivedDataPath "$scratch/DerivedData" -allowProvisioningUpdates \
  CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$team" SOURCE_REVISION="$revision" \
  2>&1 | tee "$output/archive.log"

app="$archive/Products/Applications/SwipeTennis.app"
signed="$app/Info.plist"
[[ $(value CFBundleIdentifier "$signed") == "$bundle" &&
   $(value CFBundleVersion "$signed") == "$build" &&
   $(value CFBundleShortVersionString "$signed") == "$version" &&
   $(value SwipeTennisSourceRevision "$signed") == "$revision" ]] ||
  fail "Archive identity or version mismatch. Upload stopped."
codesign --verify --deep --strict "$app"
codesign -dv --verbose=4 "$app" 2>&1 | grep -Fx "TeamIdentifier=$team" ||
  fail "Archive signing team mismatch. Upload stopped."

fetch_main
[[ $(git rev-parse origin/main:apple) == $(git rev-parse "$revision:apple") ]] ||
  fail "The published app changed during archiving. Run again for the newer build."
echo "Uploading SwipeTennis $version ($build) to App Store Connect..."
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
  -exportPath "$output/export" -allowProvisioningUpdates 2>&1 | tee "$output/upload.log"
echo "Upload completed. Check SwipeTennis in App Store Connect > TestFlight for processing and review."
