# Cloudflare API and automatic D1 migrations

## Quick Cup

**Court → Quick Cup** opens tournaments and matchmaking. Share its eight-character code or `https://swipetennis.com/cup/CODE`. The website opens `swipetennis://cup/CODE` in an already-installed iPhone/iPad app. Apple sign-in is required; the app is not on the App Store and invites do not install it.

Private cups have four or eight slots. The host starts the bracket after the human entrants are ready. New clients request adaptive bots, whose target ST is drawn within 0.3 of a human entrant before rounding. Bot ST adjusts reaction time and movement speed. Older cups retain their fixed difficulty. All rounds use seven-point, win-by-two tiebreaks. The server requires an advance from every human before accepting the next score. Optional point replay withholds the viewer’s vote until they dismiss it and tap Next point.

The Tour runs three ST divisions (below 4, 4 to below 7, and 7–10). Find an ST opponent pairs two signed-in players in the same division. Weekly Opens share an eight-slot lobby by division and UTC week, beginning Monday. A finished human match offers a two-seat rematch that opens once both players opt in. Calendar quarters define seasons. Career reads persisted results and current ST. A separate trophy table survives cup expiry. Migration 0006 also provides the aggregate SQL view `tour_engagement_daily` with UTC active and returning players, completed human matches and practice points. It covers recorded account play. Guest practice remains on-device.

### Clubs

Signed-in players can administer one club and join multiple clubs. Public clubs accept requests, and private clubs use direct invitations. Family & Friends clubs need only a name and private visibility. Public clubs still require city, region and country. Existing invite-code clubs migrate as private. The migration picks a current member as admin because the old table did not record the creator.

Club admins can create single-use invite links for public or private clubs. The app previews the club, location, admin and member count before the recipient signs in with Apple and accepts or declines. Links expire after seven days, and an admin transfer revokes pending links. Your Clubs lists the most recent membership first, with activity as a tiebreaker.

For development-signed builds, `https://swipetennis.com/club/invite/TOKEN` offers an Open SwipeTennis button that opens the same invitation through the app’s URL scheme. Release builds use `SwipeTennisUniversalLinks.entitlements`. Enable Associated Domains for the App ID and refresh the distribution profile before archiving. Debug builds retain the original profile. The Worker serves the association file. Once direct opening has been verified and the App Store listing is live, set `CLUB_UNIVERSAL_LINKS_ENABLED=true` on the Worker to enable automatic iPhone App Store fallback. The download route looks up the listing by bundle ID, with `APP_STORE_ID` as an optional override for an unlisted release. For beta distribution, set TESTFLIGHT_JOIN_CODE to the eight-character code of the public TestFlight link. The install button uses that link when the App Store lookup has no listing. Admins can tap Text an invite inside the club to compose a message for one recipient. Recipients reopen that same text link after installing.

Club draws reuse Quick Cup rooms, add a two-human minimum and keep a permanent match history even after the room expires. Standings and recaps use played human matches. Five matches qualify for the win–loss leaderboard, and calendar quarters (UTC) define seasons. The weekly recap starts on Monday (UTC). Player of the Week uses the sum of squared positive ST gaps for upset wins, with ratings captured when the players start each match.


`CUPS` is a SQLite-backed Durable Object binding. The existing Git-connected deployment applies its configuration and class migration. `0003_quick_cups.sql` adds the account/cup index to D1. No new secrets or manual production commands are required. If the provider rejects the binding or migration, correct the existing build token's Worker deployment permissions and rebuild the same GitHub commit; do not deploy locally.

Authenticated endpoints are `GET/POST /api/cups`, `GET /api/cups/CODE`, `POST /api/cups/CODE/{join,ready,start,leave}`, and WebSocket `/api/cups/CODE/matches/{semi-1,semi-2,final}/socket`. Public `/api/cups/capabilities` identifies protocol version 2 with `stRankings: true`. The Worker verifies the existing session before forwarding identity to a private room. The room serializes roster/results and enforces membership, host-only starting, capacity, readiness, score progression, snapshot ownership, message sizes and message rates. Creation and result delivery can be retried safely.

The first human in each match runs the native simulation. The other sends typed controls and receives 20 Hz snapshots. Both see their own baseline at the bottom. The room checkpoints each scored point and periodically saves live state. This is casual peer-authoritative play, not server-simulated anti-cheat. ST is a social skill estimate on top of this peer-authoritative game. Host latency affects the remote player; authoritative anti-cheat and cross-region competitive validation remain future work. Missing players have 60 seconds to join or reconnect. One missing player forfeits; two missing players cancel the cup. Cups expire after 24 hours; results and account indexes are removed 30 days later. Account deletion anonymizes shared bracket entries and forfeits unfinished participation.

After starting the local Worker and applying local migrations, run `npm run test:api` and `npm run test:cups`. The cup integration suite creates fictional local accounts and exercises four-human/mixed cups through real WebSockets, including reconnect checkpoints and final results. Native UI tests may use simulator-only environment variables `SWIPETENNIS_LOCAL_TEST_URL=http://127.0.0.1:8788/api/`, `SWIPETENNIS_LOCAL_TEST_USER`, and `SWIPETENNIS_LOCAL_TEST_TOKEN` with a matching seeded local session. These overrides are compiled out of physical-device builds; production authentication is unchanged.

The native iOS app calls **https://swipetennis.com/api/**. The existing **swipetennis-com** Worker serves the website assets and the app's JSON API. Production configuration lives in the repository-root `wrangler.jsonc`.

- GitHub repository: `Rahult21/swipetennis.com`, branch `main`
- D1 database: `swipetennisdb`
- Database ID: `179ff7a4-c542-4499-b065-b038543465ae`
- D1 binding: `DB`
- Apple audience: `com.swipetennis.app`

## Swipe Tennis Ranking

STR runs from 1 to 10 and starts at 4t. Finish two in-app matches at each difficulty to establish STR. Practice, Quick Cup, Grand Slam, career, daily challenges, and human matches count. Wins and losses earn the same qualification credit. Human opponents are assigned a tier from their pre-match STR using the 4 and 7 division thresholds. A completed local human match without an opponent STR counts as Medium and has a smaller effect on the account rating. Forfeits, simulated matches, demos, and manually entered scores give no qualification credit. Verified cup results and finished local matches use unique receipts. Previously saved solo avatar scores count when the Journal identifies the named avatar and a finished tiebreak.

Migration 0020 enables rolling STR v4. Each account switches on its next eligible current-policy result. The newest 30 eligible receipts across rated humans, verified bots and synced local play form a single window, ordered by completion time and then receipt ID. The newest result has weight 1 and the thirtieth has weight 0.5, with equal steps between them. A late upload outside the window leaves STR unchanged. The career chart shows the recorded post-match ratings for the same selection. Lifetime W/L, qualification, trophies and offline Pro Tour standings remain separate. A trophy never adds rating points. Pre-existing receipts keep their original before and after values and receive neutral round and duration weights. Legacy version 1 rooms finish under their original rules.

For rating difference `d`, expected point share is `clamp(0.5 + slope*d/(1 + 0.012*d*d), 0.05, 0.95)`. The curve starts at 0.10 and is fitted daily from at least 50 distinct established pairings, bounded to 0.075–0.125. Replay compares point share with the expectation against the opponent's recorded pre-match rating. Human gain is `0.4 * (1 + min(1, 5 / humanResultsInWindow))`. Longer tiebreaks and a return from a break can increase it. In four- and eight-player Cups, quarterfinals, league games and bronze matches get 1.10×, semifinals 1.20× and finals 1.35×. Each also gets a strength factor of `1 + 0.02 * (opponentSTR - 1)`. A two-player duel gets neither multiplier. Only server-verified brackets set these weights.

If the window begins with at least two practice results per tier before human competition, those practice results estimate the initial rating. Each tier gets two votes and the neutral starting rating gets two. Practice adjustments use 5%, 10% and 25% of standard human gain for Easy, Medium and Hard. Repeats within seven days reduce the weight. This adjustment is capped at ±0.35 and shrinks by 20% with each ranked human result. The account rating, lifetime counters and new receipt settle atomically. Check `GET /api/health?check=str` for schema readiness and algorithm ID.

### Bot difficulty calibration

D1 seeds 15 projected profiles across five play styles at Easy 3.0, Medium 5.4 and Hard 7.5. Every new cup snapshots its profiles for consistent play through the draw and across reconnects. The first eligible match per player, difficulty, and style in seven days can update the bot's measured STR against the human-only anchor. After eight distinct established players in a revision within 90 days, sufficiently off-target profiles can adjust run speed, rally pace, reaction, error frequency and tactical risk within bounded ranges. The native engine still applies its tennis movement, ball speed and contact limits. Revision history records the applied weights. Matches under a superseded revision can still contribute practice credit using the rating of that bot as played. The target values are starting estimates until enough human results arrive.

Named opponents use their own profiles, published at `GET /api/cups/avatars`. A compatible custom Quick Cup snapshots these profiles. An established human can contribute one completed, profile-verified result per avatar in seven days. The bot's measured STR uses the mean of actual minus expected bot point share over its latest 30 eligible matches from at least eight different humans. Five results played on the current revision and a gap of at least five percentage points are required to change run speed, reaction, shot pace, or errors. Hard profiles retain their starting capability levels as a floor. A profile-verified loss to an established lower-STR human also strengthens the named avatar immediately for future draws. The first loss to each player adds 0.015 to the upset adjustment, and each repeat loss to that player adds 90% of the preceding step. Upset results use unique match receipts and can count more than once a week. The upset adjustment is capped at 0.06 and the combined positive adjustment at 0.09. Court matches load the latest published profile. Solo named-avatar matches also apply the same schedule to local journal results for the player on that device.

### Evaluate predictions against ranked human results

Export only match IDs, pseudonymous player IDs, scores and settlement timestamps. Store exports outside the repository. Run the CLI with Node 22.13 or later.

```sh
npx wrangler d1 execute swipetennisdb --remote --json --command   'SELECT id,player0,player1,score0,score1,created_at FROM st_results WHERE applied=1 ORDER BY created_at,id' > /tmp/str-human.json
npx wrangler d1 execute swipetennisdb --remote --json --command   'SELECT id,user_id,level,style,revision,score_human,score_bot,bot_rating,created_at FROM st_bot_results WHERE applied=1 ORDER BY created_at,id' > /tmp/str-bot.json
node apple/Backend/scripts/evaluate-str.mjs /tmp/str-human.json /tmp/str-bot.json
```

The evaluator replays completed scores in order with both algorithms. It measures point-share mean absolute error and per-point log loss on the last 30% of human matches, always predicting before applying that score. It compares the live adaptive policy with v2, reports v3 without practice when bot data is available and evaluates a curve slope chosen on the earlier 70%. A human-only archive can compare the human rules. Measuring the value of practice requires bot history followed by ranked human play.

## GitHub → Cloudflare → D1

This follows SantaAgents' existing migration-before-deployment pattern. In Cloudflare > Workers & Pages > **swipetennis-com** > Settings > Build, use:

| Setting | Value |
| --- | --- |
| Repository / production branch | `Rahult21/swipetennis.com` / `main` |
| Root directory | Repository root (leave blank) |
| Build command | `npm run build` |
| Deploy command | `npx wrangler deploy` |

Cloudflare installs the repository dependencies. The build compiles the existing website, then runs `db:migrate:ci`. That script applies pending D1 migrations **only when Cloudflare sets `WORKERS_CI=1` and `WORKERS_CI_BRANCH=main`**. Local builds and other branches skip remote migrations. A failed migration fails the build, so the new Worker is not published against an incomplete schema. A migration that succeeds remains applied even if a later deployment fails; keep future migrations backward compatible.

`d1_migrations` records which SQL files have run. The first production build creates the app tables and indexes. Later builds apply only newly added migrations. Add new numbered SQL files under `apple/Backend/migrations`; do not edit an already-applied migration. No manual SQL paste is required.

The existing build token needs **Account → D1 → Edit** in addition to its Worker deployment permissions. If a build reports a D1 authorization error, update its Cloudflare build token and retry the build. No API token belongs in this repository or the iPhone app. Production migrations must never be added to an unguarded preview build command.

A separate API Worker or subdomain is not required. API requests use `/api/*`; other requests continue to use the existing website's assets. The native app remains SwiftUI/SpriteKit, with no website embedded in it.

## Scheduled singles and head to head

The authenticated clubs directory includes pending and accepted times for the signed-in player. POST to \`/clubs/{id}/schedule\` to propose, counter, accept, cancel or open. Times are Unix milliseconds in the next 30 days. A counter replaces the proposal ID. Either player can open an accepted court from 10 minutes before until 30 minutes after the agreed time. The second player joins through the live challenge inbox. Leaving the club removes pending plans.

GET \`/clubs/{id}/rivalry?left=PLAYER&right=PLAYER&period=all&offset=0\` returns a first-player-oriented record plus 20 results per page. The optional \`season\` period uses the current UTC calendar quarter. The caller and both players must be current members. Only completed human singles in the club count. The closest score uses smallest point margin, then largest total points, then newest match. Historical surfaces may be unknown.

## Club Nights and administration

All members can create singles tournaments, confirmed doubles draws, best-of-three series and human rotations. Tournament hosts retain the start controls. The club admin can edit details, change visibility, remove members, delete the club, set the weekly meetup and review reported cheers. One account can administer one club. Changing to private clears open join requests. Deletion requires the current name and an explicit confirmation. Active draws can block removal or deletion. Removed members can join again through the normal admission process.

Club Nights uses the authenticated nights endpoint. Selecting players defines a series or rotation. For a tournament it suggests a format and members still enroll themselves. A scheduled pairing opens a normal challenge only when a player taps Play. A disconnected or conceded match can be replayed. An expired court does not end a series. Use Rematch immediately after a played series match or open the next fixture from Club Nights. A rematch after the series is decided is a separate challenge.

The weekly meeting repeats every seven days in UTC. The in-app reminder defaults to on when a player RSVPs as available for the next occurrence. They can turn it off for that meetup. Membership removal and leaving clear them. An opted-in player sees a reminder in My Clubs during the last 30 minutes. Doubles rooms persist completed scores and the reason under each club, event and match. Partnership records group both player IDs and exclude unknown and conceded finishes. Only an all-human singles tournament with four or more players and a played final awards a Club Champion record. A unique draw code prevents repeat titles.

## Pro Tour pilot

Apply 0018 and 0019 before the updated Worker. The app checks the optional tourJournal flag on GET /me before sending Tour results and drains older sources first. A pre-pilot Worker leaves the Tour queue intact. Each result is private to its owner and keyed by match UUID. Pilot servers accept South Coast 250 and Melbourne Major. Express servers also advertise `expressJournal` on GET /me. The client leaves newer results on the device until the server supports them. All four supporting stops use seven points. Majors and Season Finals use ten. Every match requires a two-point margin, including extended tiebreaks. Skipped stops and simulated matches never upload. Tour rows appear in /journal and bypass rating, coaching and human club results. The draw, season points and titles live in the device career save.

## Verify the deployed result

- [Tour readiness](https://swipetennis.com/api/health?check=tour) requires both tourReady and expressJournal to be true. Missing fields mean the prior Worker is still serving requests. A 503 means the required tables could not be verified. This read-only check does not exercise account sync.
- [API health](https://swipetennis.com/api/health) returns `{"ok":true,"rulesVersion":3}`.
- [Point standings](https://swipetennis.com/api/leaderboard?metric=point) returns ten clearly marked example entries before real results exist. This request also verifies that D1 tables are available.
- Open SwipeTennis on the iPhone, choose **Play & practice**, then complete **Sign in with Apple**. The first sign-in creates the private Apple subject record in D1. Completing a point sends its Coachability events. Complete a game/set to rank in those categories.

Apple's identity token is checked against Apple's public keys, issuer, app audience, expiry and a single-use server nonce. No Apple private key is required for this token-validation flow.

## Data and rankings

- Authenticated `PUT /api/me/profile` stores a confirmed first and last name for the session’s user ID. Login and `GET /api/me` return the profile. Standings, cups and tour records resolve names by ID. Unconfirmed older accounts retain their legacy public label.
- Migration `0002_email_username_masks.sql` hides the old domain suffix for existing accounts. Because full emails were never stored, the first-five-character name is refreshed at the next verified Apple sign-in. Scores and account IDs are preserved.
- Rule 7 records recovery-and-split consistency once per point (opportunity `0`): +2 if every eligible baseline exchange qualifies, otherwise −1. Intentional net approaches are exempt; points without an eligible exchange score neither. Repeated rule-7 entries or nonzero opportunity IDs are rejected.
- Points are recalculated server-side as +2 / −1 from distinct rule opportunities. Repeated uploads are idempotent, saved results cannot be edited, and a session belongs to one account.
- Point winners are checked against tennis scoring before completed games or sets can rank. Optional standalone tiebreaks count only in the point category.
- The client reports coaching outcomes; this is not authoritative server replay or App Attest anti-cheat enforcement.
- Bearer tokens are hashed in D1 and held in the iOS Keychain, expiring after 30 days. The app checks Apple credential state, supports sign-out and app-account deletion, and queues offline results per account.
- Deleting an app account removes its user, tokens, sessions and scores. Apple's authorization association can separately be removed in Apple Account settings.
- Example scores are generated response fixtures and are never stored as real accounts.

## Local validation

With Node.js 22 or newer installed, from the repository root:

```sh
npm ci
npm run test:api
npm run build
npm run db:migrate:local
npx wrangler dev --local --port 8788
# In another terminal:
node apple/Backend/tests/integration.mjs
```

`integration.mjs` only accepts a localhost Worker URL, seeds fictional users into local D1, tests API authorization, privacy, personal bests, duplicate delivery, tennis scoring, account ownership, sign-out and deletion, then removes its fixtures. It never writes to remote D1. The `wrangler.sh` helper locates Node on this Mac and forwards commands to the root configuration.

For a manually authorized production deployment, `npm run deploy` also applies pending remote migrations before invoking Wrangler. Git-connected Cloudflare deployment is the normal workflow.

References: [Workers Builds configuration](https://developers.cloudflare.com/workers/ci-cd/builds/configuration/), [D1 migrations](https://developers.cloudflare.com/d1/reference/migrations/), [Apple token validation](https://developer.apple.com/documentation/signinwithapple/verifying-a-user).

The five-character name change needs no schema migration: `email_mask` stores the new prefix on verified Apple sign-in. Existing public rows show only their already-retained prefix until refresh; no suffix or email domain is exposed.

## Club notifications

New club memberships start with singles challenges, new tournaments, tournament starts and live matches enabled. Existing memberships keep their settings. Members can turn each alert off per club. iOS asks for notification permission when the club list first loads with alerts enabled. The singles challenge alert goes only to the invited opponent while the court is open. Foreground alerts use the authenticated club event feed. Background banners require the Push Notifications capability for com.swipetennis.app and a provisioning profile with aps-environment. Set the Worker secrets APNS_TEAM_ID, APNS_KEY_ID and APNS_PRIVATE_KEY (the PEM contents of an Apple Push Notification service signing key). The minutely Worker job sends eligible events to devices with active login sessions. A missing APNs configuration leaves foreground delivery available.
