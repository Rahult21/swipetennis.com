# SwipeTennis 5B and 5B.1 · iOS 335

## What changed

Select Full Tour for 15 points events and a top-four indoor Finals. Each draw has four majors, nine Elite 1000s, one 250 and one 500. One rest window per draw is omitted. Men visit the Riviera, Bund Harbor and Seine. Women visit Gulf Pearl, Beijing Capital and Han River. Both play California Oasis, South Beach, Iberian Clay, Roman Clay, Great Lakes and Ohio Valley. The maximum is 17,750 in either draw. Finals award a trophy and freeze the standings. Skips and withdrawals earn zero. Solo results do not change STR or human rivalry records.

Pilot and Express stay available. Express has a 10,750 ceiling. Existing seasons keep their saved rules and calendar. The next Full Tour uses the prior order in that division and format, resets points and alternates the Gulf and Canadian hosts. The archive keeps titles, finishes, peak rank and previous meetings. Only compare point totals under equivalent settings.

5B.1 uses the existing courts with event-specific architecture, color and replay presentation. Check the ten additions below alongside the 13 designs in the [earlier inventory](release-5a.md). The models are generated in AwardDesign.swift. The app uses a baked image atlas as well. All designs and names still require market review.

| Stop | Trophy |
| --- | --- |
| Gulf Pearl Classic | Pearl Cradle |
| California Oasis | Desert Flare |
| South Beach Classic | Coral Sail |
| Riviera Clay Classic | Azure Cove |
| Iberian Clay Classic | Saffron Flame |
| Great Lakes Classic | Northern Compass |
| Bund Harbor Classic | Lantern Bridge |
| Beijing Capital Classic | Jade Portal |
| Seine Indoor Classic | Glass Cascade |
| Han River Classic | River Echo |

## Build acceptance

- Verify the deployed service reports fullTourJournal on /api/health?check=tour. Older services must keep unfamiliar results queued. No new database migration is required over 5A.
- On small and large phones, open both schedules. Check host, court, round and points before entry. Compare live and replay views, roof, lighting, all zooms, score text and cabinet labels for overlap. Check frame rate during longer matches.
- Interrupt a qualifier mid-point, relaunch, skip an event and withdraw from another. Verify the last saved point, single receipt, zero forfeiture points and completed AI results.
- Check fourth-place ties by major wins, titles and opening order. Test both sides of the cutoff. Everyone gets a review. A Finals win adds one trophy and zero points.
- Finish two seasons in one division, with Express and the other division in between. Check Doha to Dubai, Toronto to Montréal, retained previous labels, race reset, new seeding and retained history. Check the four-major sweep.
- On a live account, reconnect twice after an offline win. Verify a single journal row and award, no STR change and the same restored draw on a second device. Exercise concurrent saves before choosing a branch. Do not merge draws.

## Remaining original roadmap checks before broad rollout

These are acceptance criteria and pilot outcomes. Automated coverage alone does not certify them. Use the [5A runbook](release-5a.md) for detailed scenarios, safety switches and rollback.

| Phase | Evidence still required |
| --- | --- |
| 0 | Test upgrades from build 319 for all four majors on hardware, including saved match, retried final, old trophy and queued result. Reconnect twice. Reconcile IDs, score, titles, STR and H2H. Check retry on a failed migration. Record invite-to-first-point baseline and failures. |
| 0 · brand | Review names, confusing similarity and implied affiliations in launch markets with counsel. Check trophies, athletes, animation, clothing, signage, voice, music, screenshots, store copy and sharing. Record owner, source, uses, territory, platform, evidence, reviewer and date. Hold unresolved assets. |
| 1 | Verify Release signing, Associated Domains and install fallback with an approved distribution link before enabling automatic routing. Test cold, warm, fresh and signed-out invitations, used, expired and revoked links, opt-in notifications and membership rechecks. Observe two newcomers reaching a first match unaided. |
| 2 | Compare two phones after a 9–7 result changes 5–3 to 5–4. Retry, reconnect and rematch. Verify public, private and ranked boundaries, historical facts, card privacy and both players' totals. |
| 3 | Try pairs and 3–8 members, including odd rotations, shared first place, time changes, opt-out and departure. Check doubles swaps, concessions, reconnects, cheering, mute, reports, recaps and one award on replay of an eligible final. |
| 4 and 5A.1 | Observe return after a loss, interrupted saves, warm-up, Express Finals and nonqualifier review. Ask whether players want more events. |
| 5A.2 | Play Four Courts with two accounts, split 2–2 and verify mutual consent for a decider. Check group links, club reminders and challenges across time zones. |
| 5A.3 | Verify guest adoption, account isolation, two offline branches, restore, deletion and anonymization against the live service. |
| 5A.4 | Rehearse staged rollout, individual feature controls, old-client compatibility, rollback, distribution, disclosures, support and feedback. Run the private pilot. |
| 5B and 5B.1 | Complete hardware and live-service checks above. Observe how many Full Tour finishers choose another season. |

Recruit 10–15 groups including pairs and odd sizes, plus 15–20 solo players. Run apple/Backend/scripts/pilot-report.sql on the approved cohort only. Count denominators, voluntary coverage, disconnects, failed invitations and abandoned matches. Compare with the baseline after the windows close.

| Measure | Target |
| --- | --- |
| New private clubs with a human match within seven days | 60% |
| First-time pairs returning to the same club on another UTC date within seven days | 40% |
| Active clubs with at least four members and three distinct weekly players | 50% |
| Players starting the next event within seven days of the first eligible loss | 50% |
| Express starters reaching review within 30 days, including nonqualifiers | 25% |

Full Tour repeat starts are exploratory. Pause expansion for duplicate wins, inconsistent scores, exposed private data or lost saves. Preserve original saves and results. Address stalled onboarding first and test scheduled rematches if returns are weak.

The original roadmap ends at 5B. Full-set finals, an eight-player finale, additional tiers and fully bespoke stadiums are optional playtests. Licensed branding is conditional on future permission.
