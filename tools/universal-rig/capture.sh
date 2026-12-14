#!/bin/bash
# Capture a staged app with a dedicated, initially stopped iPhone simulator.
set -euo pipefail
device="${1:?Supply a simulator UDID}"
app="${2:?Supply the staged .app path}"
out="${3:?Supply a new screenshot directory}"
bundle=com.swipetennis.riglab
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = "$bundle"
[[ "$device" =~ ^[A-Fa-f0-9-]{36}$ ]] || exit 1
devices=$(xcrun simctl list devices)
grep -Fq "($device) (Shutdown)" <<< "$devices" || { echo "Need a stopped simulator"; exit 1; }
mkdir "$out"
cleanup() {
    result=$?
    trap - EXIT
    if xcrun simctl list devices booted | grep -Fq "$device"; then
        xcrun simctl shutdown "$device" || result=1
    fi
    remaining=$(xcrun simctl list devices booted) || exit 1
    echo "$remaining"
    if grep -Fq "$device" <<< "$remaining"; then echo "Shutdown failed"; exit 1; fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
docs="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$docs"
: > "$docs/ready"
printf 'Kai-Front' > "$docs/request"
xcrun simctl launch "$device" "$bundle" -rigCapture
shift 3
if [[ $# == 0 ]]; then set -- Front Turn Shape Stance Warmup; fi
for view in "$@"; do
    for name in Kai Dorian Leon Ines Amara Liv Raul Sara "Base M" "Base F"; do
        key="$name-$view"
        printf %s "$key" > "$docs/request"
        for ((i=0; i<160; i++)); do
            [[ "$(<"$docs/ready")" == "$key" ]] && break
            sleep 0.25
        done
        [[ "$(<"$docs/ready")" == "$key" ]] || { echo "Timed out waiting for $key"; exit 1; }
        sleep 0.3
        xcrun simctl io "$device" screenshot "$out/$key.png"
    done
done
