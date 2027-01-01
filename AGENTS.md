# GitHub publishing

The user has authorized publishing completed SwipeTennis changes to `Rahult21/swipetennis.com` on GitHub `main` by default. Run the relevant checks, push the latest completed changes, and verify the remote commit without asking again unless the user requests otherwise. Publish even when device deployment is blocked. Preserve unrelated work, use fast-forward updates only, and never include credentials or local build artifacts. If Git cannot reach GitHub, use the GitHub connector with the expected branch head and verify the resulting tree against the tested tree.

# Working with other SwipeTennis workers

1. Confirm the remote is `Rahult21/swipetennis.com`. Fetch `origin/main`, read its current `AGENTS.md`, and start from that commit. Use a separate worktree for concurrent work. Preserve other workers’ edits and stage only your own changes.
2. Before publishing, fetch again. If `main` advanced, review the intervening changes, integrate them into your work, resolve conflicts while preserving both changes, and rerun the relevant checks. For iOS releases, choose a build number higher than the latest published build and recheck it after integrating changes.
3. Publish to `main` by fast-forward only. Never force-push. For GitHub API updates, set the expected branch head to the exact commit you integrated and disable force. If the update is rejected because the branch moved, repeat step 2 before retrying.
4. Verify the published commit on GitHub and compare its Git tree with the tested tree. Use the published commit SHA for the release, including when GitHub creates a different commit with the same contents.

# Xcode command-line workflow

All SwipeTennis Codex workers must use the command line by default and keep the Mac available for the user’s work.

- Use `xcodebuild` for building, signing and Xcode tests, and `swift test` for Swift package tests.
- Use `xcrun devicectl` for physical device discovery, Wi-Fi installation, installed build verification and app launch. Use `xcrun simctl` for simulator management and screenshots.
- Always deploy to iPhone16pro-RT (iPhone 16 Pro), Ruchi 17 Pro Max and any other target iPhones wirelessly over Wi-Fi. Verify the wireless connection before installing. If discovery times out, retry with a longer timeout and check pairing, network reachability and device lock status. Continue with other reachable phones and report any unresolved blocker per device. Never switch to USB or substitute a simulator for a physical install.
- Keep Xcode, Device Hub and Simulator closed during routine work. Diagnose CLI failures and retry from the terminal before opening a window. A timeout alone is no reason to open additional windows.
- If a step genuinely requires a graphical interface, reuse a suitable existing window or open only the minimum needed. Keep it hidden or minimized when possible, avoid taking focus, and close only windows you opened when finished. Leave the user’s and other workers’ windows and sessions alone.

# Simulator testing

- Run all simulator tests in the background. Keep Simulator and Device Hub windows minimized or hidden throughout testing so they never take focus from the user’s work. Prefer command-line tests and screenshots that require no visible window.
- Before testing, record which simulators are already running. Use the fewest devices necessary and track each test device by UDID.
- After every run, including failures and cancellations, stop the test processes, shut down each simulator started for the run, and close its windows. Verify that those devices are shut down so they release memory.
- Remove temporary simulator clones, disposable devices, and scratch files created for the run. Preserve user data, reusable devices, and requested test results. Leave simulators in use by the user or other tasks alone.

# Native iOS releases

For each commit that changes the SwipeTennis iOS app under `apple/`, run the relevant checks and push the commit to GitHub `main`. Install the signed build from that commit over Wi-Fi on both iPhone16pro-RT (iPhone 16 Pro) and Ruchi 17 Pro Max (iPhone 17 Pro Max).

Build from a clean checkout of the verified published commit. Set `SOURCE_REVISION` to its full SHA. Verify the signature, `SwipeTennisSourceRevision`, and `CFBundleVersion` in the signed app before installing.

Serialize installs across worktrees on this Mac. Run the installation and verification steps for both phones under one exclusive advisory lock on `/Users/rahulthakur/Documents/SWIPETENNIS/.ios-install.lock`. Use Python’s `fcntl.flock` with `LOCK_EX`, keep the file open for the entire operation, and leave the lock file in place. The system releases the lock when the process exits.

While holding the lock, fetch `origin/main` before each install and check the device’s installed build. If a newer app revision has landed or the device already has a higher build, stop the stale install. Reconcile with the latest published app, verify it includes your changes, and build and verify that revision before proceeding. Never downgrade a device or reuse a build number for different app changes.

Verify the installed build number on each device against the signed app. Launch the app on each unlocked target. Report the published SHA, build number, and each device’s installation and launch status, including any signing, connectivity, or lock blocker.

# TestFlight distribution

Whenever the user asks to send a SwipeTennis update to TestFlight, automatically add that build to the **Friends and Family** external testing group and submit it for external testing without asking for separate confirmation, unless the user specifies otherwise.

After Apple processes the upload, provide concise “What to Test” notes for the changes and complete any required TestFlight review submission. Verify the build number, group assignment and status in App Store Connect. Report whether the group can install the build or whether processing, review or another blocker is pending.

# Release handoff

After each release, include a brief hands-on checklist with the actions to try and the expected results. Distinguish checks that need two players or a live backend.
