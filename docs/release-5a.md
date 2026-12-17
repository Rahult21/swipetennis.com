# SwipeTennis 5A private pilot

## Distribution and rollback

Use the existing Git deployment. Migration 0021 is additive. Confirm that `/api/health?check=5a` returns `careerBackup`, `clubSeries` and `pilot` at version 1. Check `?check=tour` and `?check=str` as well. An old app must still be able to sign in, load clubs, finish a match and see its rating. Keep a signed previous build and retain the database tables if rolling the Worker back.

The Release configuration requests Associated Domains for swipetennis.com. Verify the production profile and app ID support it before archiving. Verify the live association file matches the signed app. Use the existing private TestFlight process after approval. Do not publish a public join link for a private cohort. If a listing or an approved beta link is available, verify Install SwipeTennis before enabling automatic store fallback. Debug builds use Open SwipeTennis on the landing page. A new install can reopen the original message or paste the link into My Clubs. The app never reads the clipboard automatically.

Pause invitations for any lost progress, duplicate reward, exposure of private data, or score disagreement between players. Retain the two build numbers, timestamp, screen and reproduction steps. Do not collect sign-in tokens, addresses, invitation links or save contents. The service owner can set `PAUSE_CAREER_WRITES`, `PAUSE_PILOT` or `PAUSE_CLUB_EVENTS` to `true` to suspend backup changes, telemetry ingestion or group-link and club-night actions respectively. Backup reads and local play stay available. Restore the prior Worker for broader failures. Before resuming, replay the failure and verify both accounts, original saves and match counts.

## Acceptance runs

- **5A.1** Start Express, win and lose in qualifying, skip an unplayed stop, withdraw mid-match, relaunch on match point and finish the nine-stop calendar. Verify no points or played loss for withdrawals. Check fourth-place ties, a missed Finals review and an indoor Finals win. Repeat a season with the same avatar and a different avatar. Compare surfaces, previous meetings, season titles and trophies. A return warm-up must leave the draw, practice slot, journal, STR and coach totals alone.
- **5A.2** Use different signed-in players. Open a single-use invitation twice, then a group link before and after approval, revocation and expiry. Test a clean install and an installed phone. Confirm that unrelated players cannot see a private draw. Check incoming opponent, pinned rival, before and after scores and initials-only sharing. Start a Four Courts challenge, split 2–2 and require two votes for a deciding match. Confirm one result per played match and no tournament award. Run odd rotations with 3, 5 and 7 members. Counter a scheduled time, confirm it, clear it, cross time zones and test departure. Change a doubles partner, confirm again, concede, disconnect and reconnect from both ends. Check the weekly reminder in My Clubs.
- **5A.3** Test a guest claim, a second account on the same device and the same account on two devices. Back up a title and a live match, play offline on both, upload one branch and verify that the stale device must choose. Restore, recover the prior local copy, remove only the cloud copy and test account deletion with a disposable account. Verify no cross-account progress, duplicate trophy, rewards or STR credit. Backup includes saved game state and metadata. It excludes other accounts and the separate journal. The service holds one compressed copy per account. SHA-256 detects corruption. This is not end-to-end encryption.
- **5A.4** Use an approved private cohort of 10–15 clubs including pairs and odd groups, plus 15–20 solo players. Test small and large iPhones, interruption, relaunch and poor connectivity. Record invite failures, unexpected departures, duplicate receipts, disconnects, time to first point, and the one-more-season response. Check the handoff with the app closed, signed out and already playing. Confirm deletion, storage disclosures, feedback route and support contact before distribution.

## Measurement

Bind `:start` in `apple/Backend/scripts/pilot-report.sql` to the UTC enrollment start in Unix milliseconds. Run read-only against the pilot dataset, with only approved pilot clubs in the cohort. The club rows cover all private clubs created in this interval in the selected dataset. For a shared production database, limit `clubs_in` to the agreed club IDs. Report denominators, percentages and the coverage of voluntary diagnostics. An empty denominator is pending. Wait for complete windows.

| Outcome | Target |
| --- | --- |
| Private club completes first human match within 7 days | 60% |
| First pair plays again on a different UTC day within 7 days | 40% |
| Club with 4+ members has 3+ distinct human participants in a week | 50% |
| Next event entered within 7 days after first loss with another event available | 50% |
| Express starter opens a season review within 30 days, including missed Finals | 25% |

The first three outcomes use existing completed human club results. The last two use voluntary, account-linked steps. The device queues up to 200 steps. Disabling clears unsent steps. The API accepts fixed stages, timestamps and run UUIDs and keeps the first observation per account, run and stage. The existing hourly cleanup removes steps older than 90 days. Account deletion cascades to steps and backups. Never export raw identities or infer retention from unmatured rows. Review the steps by stage for drop-off before expanding.

## Artwork and distribution review

| Asset group | Source and review items |
| --- | --- |
| Chase the Four | Procedural designs in `AwardDesign.swift` — Harbor Sunrise, Clay Blossom, Garden Braid, Midnight Beacon |
| Express | Southern Swell, Solar Orbit, Terrace Arches, Copper Helix, Meadow Fan, Linden Knot, River Bend, Night Skyline, Four Peaks |
| Tournament identifiers | Review `ProTourStop` display names and `AwardEdition` identifiers on screens, receipts, older saves and screenshots. Check names and silhouette similarity in each launch market. |
| Avatars and animation | Reconcile `apple/AvatarCredits.md` and `apple/MotionCredits.md` with the shipped assets and attribution terms. |
| Audio and store materials | Confirm rights for the files in `apple/AudioSources`, music, screenshots, product name, icons and promotional copy. |

The design inventory is for review. Record the reviewer, territory, evidence and approval date separately before public release. Store listing, privacy disclosures, provisioning, outside review and actual participant outcomes require independent confirmation.
