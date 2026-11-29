# Briofold Android rebuild — execution ledger

Current phase: **3 (permissions, Setup Health, Done)**.
Acceptance: **OPEN** until Android build, unit tests and preview verification are evidenced.
Date: 2026-10-17
Scope: Phase 1 data-only implementation; phases 2–6 NOT started. Phase 0 evidence gates remain OPEN.

## Initial source audit
Read: apps/mobile/AGENTS.md, AndroidManifest.xml, MainActivity.kt, BriofoldApp.kt,
BriofoldTheme.kt, ForwarderScreen.kt, ReceiptStore.kt, ReceiptSyncWorker.kt,
ReceiptCapture.kt, ReceiptForwardPolicy.kt, ReceiptInboxRecovery.kt,
ReceiptBootReceiver.kt, AppPreferences.kt, apps/mobile/README.md,
docs/design/tokens.css, apps/web/src/components/sms-devices.tsx,
apps/web/src/lib/pairing-qr.mjs, apps/web/src/lib/dashboard-navigation.ts,
backend/internal/checkout/physical_devices.go,
backend/internal/checkout/phone_forward.go, receipt_pipeline.go,
infra/migrations/0045_pg06_physical_phone_multi_account.sql,
docs/adr/0001-native-android.md. See docs/design/ANDROID-PHASE0-AUDIT.md.

## Phase 0 planned/staged changes
- Canonical uploaded HTML, final prompt, exact Compose spec, phase prompts and resolved CLAUDE.md.
- Web-sourced BriofoldTokens.kt and BriofoldTypography.kt.
- Neutral full light/dark BriofoldTheme.kt.
- Custom reference primitives BriofoldComponents.kt.
- Non-shipping BriofoldTokenPreview.kt showing colours, type and primitives.
- Phase 0 root-cause audit.

## Explicit decisions
- Preserve original signed receipt path and encrypted queue; Phase 0 has no capture, permission, pairing, Go or web behaviour changes.
- The screenshot geometry comes from the spec; web dashboard controls semantic theme colours/typography and global radii.
- Keep current QR token contract (43-char token, expires in 5 minutes). Do not ship mock eight-character codes.
- Separate "server forwarded" from "payment verified". Server ACK does not verify funds.
- Do not show a shop name until the server supplies an authenticated name.
- Keep existing current /w/{workspaceId}/payments/devices path; do not invent /en or /bn routes.
- New copy overrides in final prompt §0a. Source HTML is never production data.

## Needs-web-change / backend dependencies
- Web: real "Open in app" pairing deep link; code copy already exists.
- Go: a pre-consent validation endpoint returning shop name, without consuming token; structured claim errors.
- Go: sender profile and verified/forwarded metrics; distinguish revocation vs projection-stale cases.
- Android Phase 1/3: Room migration and Setup Health require queue-safe rollout.
- Play-distribution/SMS permission exception cannot be confirmed.
See audit for exact files and evidence.


## Phase 0 source-of-truth token mapping (web -> Compose)
- Source: docs/design/tokens.css, operational dashboard roles (not screenshot demo palette).
- Light: canvas #F5F5F1, surface #FFFEFB, raised #FFFFFF, subtle #EEEFEA, border #E2E5DE, text #203148, secondary #5C6874; functional success #285D42, warning #77511D, danger #9C3134.
- Dark: canvas #181C20, surface #20262B, raised #293138, subtle #252C31, border #333D44, text #E6EAE7, secondary #ACB7BF; functional success #B2DEC1, warning #F0D092, danger #F5B4AE.
- Radii: control 6dp, panel 10dp, dialog 12dp (from web). Reference-only fixed primitives preserve their geometry. Font: existing web Hind Siliguri regular 400 and medium 500.
- Composable role type table: BriofoldTypography.kt matches reference line-height ratios; no 600/700 text.
- Material plumbing overrides neutral light/dark surface containers; prevents default tonal fallback.

## Actual QR/code + web/API handoff (later phases must NOT guess)
- Web route: /w/{workspaceId}/payments/devices; managing phones requires authorized workspace owner/admin. Web SMS devices -> Connect phone -> phone name -> Create pairing QR.
- Proxy POST /api/go/workspaces/{workspaceId}/phones?environment=live|sandbox -> Go POST /v1/workspaces/{workspaceID}/phones; request has name, response id/pairing_token/expires_at.
- Go randomCapability() generates 32 random bytes as unpadded base64url: 43 characters. Regex accepts 24–160 as a range, but emitted token is 43 characters; valid 5 minutes per migration 0045.
- Web QR payload: briofold://pair?token={token}, created by apps/web/src/lib/pairing-qr.mjs. Android deep-link VIEW intent not yet registered. UI offers full-token copy but no "Open in app" action.
- Android scan currently only fills input field. Signed POST /v1/device/claim sends pairing_token + public_key. Response gives id/physical_device/workspace_id/environment, not shop display name. No non-consuming code validation identified; claim consumes token. Do not invent shop name.
- Device configuration endpoint /v1/device/configuration, signed SMS intake /v1/device/phone-events. Durable receipt ACK is not financial verification.
- Required later web/Go: pre-consent display-name validation, structured invalid/expired/revoked errors, server-managed sender profiles/real totals, dashboard app-opening link.

## Checks
- Design docs, theme and components: committed on draft PR #72. Screenshot JPG attachments have not been added to docs/design/screenshots/; setup incomplete.
- Gradle assembleDebug: NOT RUN successfully (no local Gradle/Android SDK; GitHub CI stopped before steps).
- Unit tests: NOT RUN (CI did not execute steps).
- CI: Actions run 39018411221 FAILED. All four jobs stopped after ~3 seconds with zero steps. Android job log returned 404 BlobNotFound. This is not evidence of a Kotlin compile/test failure or success; runner/account blocker unconfirmed.
- Emulator 360dp/412dp: NOT RUN; reference side-by-side match table pending.
- Screenshots side-by-side/match table: NOT RUN; no production screens touched.
- Real device screen-off 30min: NOT RUN (Phase 6).
- Backend / DB / migrations: UNCHANGED.


## Phase 1 — implementation (2026-10-17)
- ConnectionState.kt: sealed Unpaired, Pairing, Active, Degraded(reason), PermissionsIncomplete(missing), Revoked with deterministic reducer. ReceiptRepository exposes a StateFlow to later UI phases. No view is wired to the new state yet: that is intentionally deferred to Phase 4.
- ReceiptAuthInterceptor in ReceiptRepository.kt: **central** treatment of 401/403 on signed authenticated requests (claim explicitly excluded); sets Revoked and clears active pairing/Keystore signing key. HTTP 5xx/network errors set Degraded without requesting re-pair. Non-consuming QR validation API remains absent.
- ReceiptStore.kt: explicit revoke quarantine, retained original legacy encrypted outbox, server-configured forward_sources, and deterministic enrollment ownership gate. Revocation does NOT erase staged or pending SMS. Future re-pair to a different store does NOT retarget held evidence. A new pairing clears revoked state but never rebinds old receipts.
- ReceivedSmsRoom.kt + ReceiptStageRepository.kt: new Room SQLite staging database with Keystore AES-GCM encrypted SMS and stable UUID before original encrypted SQLite outbox upload. Explicit **two-stage, idempotent** mirroring and crash recovery, not a destructive conversion of historical receipt-outbox.db v2. Per-message received/mirrored/sending/failed/sent state, attempts and safe reason code. Room staging uses a separate Keystore alias. Existing outbox remains immutable authority for device-signed ACKed upload.
- ReceiptCapture.kt: enqueue staged data first and schedule existing expedited network-constrained WorkManager. SMS and notification callback work executes off main thread. No consent scope expansion.
- ReceiptSyncWorker.kt: recover Room stage before sending, keep original event ID/enrollment, exponential retry and stable durable-ACK semantics, quarantine cross-shop evidence, update Room status only after server durable ACK. Select eligible queue entries rather than blocking a newly paired workspace on another shop's held rows. No payment confirmation inferred from forwarding ACK.
- ReceiptForwardPolicy.kt + ReceiptInboxRecovery.kt: sender allowlist supplied by server config; no provider hardcoding in collection/recovery; OTP and unrelated messages rejected.
- Existing ForwarderScreen.kt touched **only to supply context to centralized transport interceptor**; no layout/copy/interaction or new app screen was changed. Go/web/backend unchanged.
- Gradle app module: Room runtime + kapt compiler added; Kotlin 2.0.21 and Room 2.6.1. New JVM unit tests: ConnectionStateTest, ReceiptAuthInterceptorTest, updated ReceiptForwardPolicyTest.

### Phase 1 tests & known manual gates
- JVM tests authored but **not executed successfully** (local Android SDK/Gradle not installed; GitHub workflow runs 39022485840 and 39022772191 ended before steps in all four jobs, as with Phase 0).
- Room database schema creation / Keystore encryption / preexisting outbox v2 preservation need actual Android emulator instrumentation. No screenshots required for this no-UI phase.
- 401/403 from an authenticated device quarantines credentials. Distinguish transport 403 and temporary 503. Finer-grained legacy-binding 403 vs physical-device revocation remains a **backend contract question**.
- Worker process death at Room insert/mirror/ACK boundaries and >500-receipt backpressure require simulated/device stress tests.
- A Room staged or pending message from a revoked/different seller is **held and never re-signed under another identity**. Restoring the same original enrollment requires explicit authenticated operator recovery; no untrusted automatic replay.
- Notifications/battery/OEM health checks intentionally wait for Phase 3; only RECEIVE_SMS state is currently evaluated, with no invented permission claims.
- Next steps Phase 2 only after acceptance decision. No UI changes this phase.

## Phase 1 latest verification
- Implementation commits: b0be7d9, 9a48133, f6ae7bb (draft stacked PR #73).
- Last CI: https://github.com/masharzy/ekmivo/actions/runs/39022772191 — **FAILED before jobs executed steps** (all 4 jobs had 0 steps; ~2–3 seconds each). Cannot assert Kotlin compile, Room schema generation or JVM tests have passed.
- No emulator instrumentation evidence; no binary release, deployment or production migration.
- Phase 1 implementation is on a review branch, NOT merged to main and NOT accepted.
- Phase 2/3/4/5/6 remain not started.

## Next
Phase 0 follow-up: full typography-scale preview, Section 5 topHairline, exact type line heights, neutral Material surface roles and a static reduced-motion pulse. No new shipping screen.
Close Phase 0 acceptance only after the Android CI build/test and preview validation.
Then **Phase 1** (connection state/data layer) in a new deliberate phase,
following docs/design/briofold-phase-prompts.md; no UI changes in Phase 1.


## Phase 0+1 fork CI evidence (2026-10-17)
- EC Education fork base was identical to upstream main `25f1163f` at test branch creation.
- Run 39031955533: Android `gradle --no-daemon :app:assembleDebug :app:testDebugUnitTest` **PASSED** (BUILD SUCCESSFUL in 3m 40s), Go **PASSED**, Docker **PASSED**; Web lint failed on existing hosted-invoice source.
- Run 39032346329: Android **PASSED**, Go **PASSED**, Docker **PASSED**, Web lint **PASSED** after targeted hosted-invoice fix. Broader source-assertion release gate then reported six outdated patterns.
- Run 39033193573: only `tools/testing/pg06-physical-phone-contract.test.mjs` and `tools/testing/public-pay-design.test.mjs` executed: **10 tests / 10 passed / 0 failed**. Android, Go, Docker, full web explicitly **skipped** in this final targeted run to save CI usage.
- Source-assertion checks now reference the actual central device-signature transport context, Room queue guard, dashboard SMS-device module and normalized payer/locale-neutral route contracts. No payment/backend logic was changed to satisfy outdated literal assertions.
- The fork-only CI skip workflow is NOT promoted to upstream; original full CI remains unchanged. A new upstream full CI green run is **not** claimed.
- Phase 0 preview image comparison (360dp/412dp), Room/Keystore device instrumentation, and 30-minute Samsung background checks remain **PENDING**. User approved promotion after passing Android plus targeted contract checks; passing unit tests is not evidence of on-device production validation.

## Phase 2 — Pairing screens implementation, pending device visual acceptance (2026-10-17)
- Added Welcome, Camera permission, in-app CameraX/ML Kit scanner with 150dp bracket overlay + torch, consent Confirm sheet, Connecting, and complete token code entry. No Phase 3 permission wizard, Phase 4 Home, or backend rewrite.
- Added Android ACTION_VIEW deep link for `briofold://pair?token=`; token is validated for exactly 43 unpadded base64url characters (the current actual emitted format), and never consumed before the user presses Confirm and connect. A copyable full code and explicit clipboard Paste are supported for one-device merchants.
- User authorized generic workspace wording in place of a server-verified shop name; real identity is established by one-time signed POST /v1/device/claim. No invented shop name/avatar. QR success goes immediately to Confirm and only button action consumes the token.
- UI text is loaded from separate BN and EN resources using the selected Briofold app language, not Android system locale. Demo payment providers and guarantee claims are not shipped. Copy identifies SMS forwarding, not payment settlement.
- Successful claim stores original backend enrollment, consent timestamp/version, schedules WorkManager, then hands control to the preexisting permissions/Forwarder flow. Phase 3 will replace those legacy permissions screens.
- Camera uses CameraX PreviewView and local ML Kit analysis only after CAMERA grant; no frame/photo is persisted/uploaded; scanner releases use cases on disposal.
- Code entry represents a real 43-character capability across eight grouped visual cells instead of fake eight-character demo value; long tokens necessarily differ from reference's 8-cell single-character placeholder. 'Paste code' link was required by Final Prompt §3.3c.
- Phase 2 icon tile and screen hierarchy follow spec 3.3/3.3a/3.3b and web-derived theme tokens. Real-camera device photos/screenshot match table at 360dp and 412dp still NOT VERIFIED; user will review generated APK.
- Fork Android-only CI will build `:app:assembleDebug :app:testDebugUnitTest`; its debug APK is for testing, not a release signing/distribution claim. Do not copy fork CI-skip workflow upstream.

### Fork Android CI result (2026-10-17)
- Phase 2 validation: https://github.com/easyeducation556644-ux/ekmivo/actions/runs/39035147227: **SUCCESS**, `:app:assembleDebug :app:testDebugUnitTest` both passed (BUILD SUCCESSFUL in 2m 37s); debug APK `briofold-kotlin-debug` (artifact #12101587617).
- Web, Go and Docker deliberately **skipped** for this phase on the fork to conserve CI usage; the upstream CI YAML stays unmodified.
- Original reference screenshot comparison at 360dp and 412dp is **NOT DONE**; APK sent to owner for visual and device pairing acceptance. The generic copy for shop name was explicitly approved by the owner.

## Eight-character pairing polish — 2026-10-17
- Freshly generated physical-phone pairing capability is 8 uppercase non-confusable symbols from a 32-character crypto/rand alphabet; 40 bits of random entropy. Existing digest, database-enforced 5-minute expiry, single-claim consumption and server validation preserved. Legacy longer claim tokens remain briefly valid for compatibility; no database migration.
- SMS devices modal shows 8 individual cells with Copy button; QR uses the same token. Android eight-cell input accepts typing/paste via a single backing editor and automatically opens Confirm after 8 characters; server claim still requires explicit consent.
- EN/BN switcher at top right, new installs default English; dark palette uses reference #0F0F0E, #181817, #222220 and theme follows system setting unless explicitly changed. Steps shortened per owner feedback.
- Fork targeted CI https://github.com/easyeducation556644-ux/ekmivo/actions/runs/39037292999 **SUCCESS**: Go TestPhysicalPairingCodeShape PASS, focused Node QR/web contract tests 4/4 PASS, Android :app:assembleDebug and :app:testDebugUnitTest PASS. Full unrelated web/Go/Docker jobs were intentionally skipped. Fork-only CI workflow not promoted.
- Debug artifact #12103270511; locally extracted APK SHA-256 5f19c1ab6a95ef76f2af7a9bd91131951cbe98924fc92bc319ac30e9f2fb8f9d (43,092,147 bytes). Device screenshot acceptance pending. Backend deployment required to issue the new codes in production.

## Phase 3 — Setup Health, permission wizard and Done (2026-10-17)
- Flow correction: Welcome step 3 is now “Scan the pairing QR code shown on your dashboard.” (BN equivalent). No separate build made solely for copy.
- SetupHealth.kt: re-evaluate on each activity RESUME: RECEIVE_SMS, POST_NOTIFICATIONS on API 33+, PowerManager battery exemption, manufacturer detection and existing encrypted queue error/backlog. OK/MISSING/UNKNOWN are explicit; a Samsung sleeping-app setting is never falsely shown OS-verified.
- SetupPlan and SetupPlanTest: ordered SMS → notification → battery → Samsung OEM (Samsung only). Already granted steps skipped; Samsung guide completion is an honest manual acknowledgement, **not** a verified OS state. Re-surface when a delivery backlog/error appears.
- SetupWizard.kt: same spec-sized header, 4 progress bars (22×4dp), centered 76dp icon tile, 19sp title, 13sp body, live status tags, primary system dialog/settings action, why-needed disclosure. Denied and don't-ask-again handled via app settings, no silent skip, callback/resume recheck. Done screen uses generic copy (user approved not showing unverifiable workspace name), Start goes to current app.
- BriofoldApp.kt: after claim, show wizard, not old Forwarder screen; existing paired phones with missing setup re-enter wizard. Home fix card only when health requires attention; Settings reliability card shows real status and Fix link. No Phase 4 Home redesign.
- Foreground service: low-importance channel with notification returning to app, started only from a visible Activity following completed setup; network delivery still handled by WorkManager with encrypted Room/legacy outbox retries. Does not start from BOOT_COMPLETED. Android 15+ may impose a dataSync FGS time limit; **never** claim guaranteed always-on operation.
- AndroidManifest: narrowly required POST_NOTIFICATIONS, REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, FOREGROUND_SERVICE, FOREGROUND_SERVICE_DATA_SYNC, and non-exported dataSync service. Camera still only requested by explicit scanner action; READ_SMS remains opt-in for recovery, not part of setup wizard.
- Existing paired credentials and unsent receipt database are preserved. No Go or Web API changes in Phase 3.
- Distribution observed in this workflow: sideloaded test APK. Google Play's restricted SMS/FGS declarations would require separate review before Play submission.
- CI: build + unit tests on EC Education fork; do not run unrelated backend/web/Docker jobs; do not promote fork-only workflow gating to upstream.
- User explicitly owns live SMS/API device tests and device screenshot checks; these are NOT counted toward code/architecture/CI implementation acceptance. Their absence must still be disclosed honestly.

### Phase 3 CI evidence and hardening
- First fork Android run 39042607345: `assembleDebug` + `testDebugUnitTest` **PASSED**; unrelated Go/Web/Docker skipped.
- Final refinements: language switch also on the wizard, revoke/permissions change stop running forwarding FGS, on Android 15 `Service.onTimeout` stops the dataSync service and requeues background work instead of promising limitless FGS runtime.
- Owner will verify the real on-device flow and appearance; real live payment SMS and API delivery are excluded by request from the code-completion gate.

### Delayed forwarding detection
- A pending encrypted receipt older than 10 minutes triggers Setup Health warning even without a transport error, based on the existing SQLite pending table's creation timestamp. No SMS plaintext is read; the existing WorkManager transport and outbox are untouched.

### Final Phase 3 Android validation
- Fork CI https://github.com/easyeducation556644-ux/ekmivo/actions/runs/39043254003 passed :app:assembleDebug and :app:testDebugUnitTest (other unrelated Web, Go, Docker jobs deliberately skipped).
- Debug APK size 43,125,139 bytes, sha256 fbc9a69669f573852d0c5eda7178429e879ae8848acbb8f65b8877cf4c5e55b1.
- Live device SMS/API and screenshot QA are owner-run; not verified in this session and intentionally excluded from user-defined code-completion acceptance.

## Phase 4 — Home, Disconnected and two-tab nav (2026-10-17)
- Exact reference structure targeted: 34dp logo header with state-derived chip, 136dp two-ring pulse and 112dp hero core, 3 equal stats, 30dp neutral sender tile, hairline feed rows, detail bottom sheet, and 2-item slim navigation bar (Live + Settings, no empty Inbox tab). Navigation leaves Phase 5 Settings presentation unchanged.
- The repository StateFlow drives Live/Syncing/Offline/Needs attention/Revoked. Revoked displays a no-retry Disconnected screen with a Reconnect entry and a *conditional* link for real queued receipts; original revoked receipt evidence stays encrypted.
- Stats and feed are sourced off-main-thread from the existing Keystore encrypted SQLite outbox and encrypted Room staging. Rows include real source, SMS amount if parsed, masked sender, actual intake time, attempts, safe delivery status and retry scheduling. No demo transactions, provider names/colours, or fictional balances.
- **Honest semantic limits:** financial verification totals are NOT available from the Android server contract. The hero shows retained forwarded SMS amount only when every retained forwarded SMS has a parsable amount, labelled "Forwarded in history", never "Verified today". The forwarded stat counts retained history (last 60 ACKs + unsent rows), not an authoritative all-time count. Unknown sender uses neutral brand tile. Shop name is "Briofold", because the pairing API has no verified display name.
- No API, financial, auth, migration or SMS ingestion changes. Existing Phase 3 setup and permissions stay in place.
- Build and unit tests to run only for Android on the EC Education validation fork; fork-only workflow skip conditions must not be promoted upstream.
- Still pending: emulator screenshots at 360dp/412dp (both themes), pixel comparison against HTML, real-device revoked/re-pairing and SMS evidence tests. Do not claim screenshot-perfect or fully accepted until those checks are complete.

### Phase 4 correctness refinements
- CI run 39046527537 passed Android `assembleDebug` + `testDebugUnitTest` on initial implementation.
- CI run 39046974983 passed Android `assembleDebug` + `testDebugUnitTest` on real durable Room `sent_at` query. Intake timestamp is no longer mislabelled as forwarding timestamp; when unknown UI says so. Room failed-state records provide the failed count rather than the limited feed slice. An unavailable data source is explicitly shown as unavailable, not zero transactions.
- Final ring colour reflects state: green when Active, amber when degraded; reduced motion remains respected.
- No owner screenshot QA claim. Payment verification totals remain unavailable; all visible figures refer only to locally retained forwarded SMS.

## Phase 5 — Settings, diagnostics and live device-health regression fix
- Settings cards follow design spec §3.7: real device identity (model, not invented shop), last signed heartbeat, SMS/notification/battery/Samsung setup values, language and System/Light/Dark segmented choices, diagnostics entry and destructive disconnect confirmation sheet. The SMS queue is protected by the existing encrypted Room/SQLite unsent guard. Local disconnect does not pretend to revoke the handset remotely: the confirmation explicitly instructs removal in the web dashboard.
- Diagnostics: signed connection test, opt-in READ_SMS missed-inbox recovery, sanitized OS/app/health metadata text share (no SMS bodies, payer numbers, IDs, private keys) and app version. A connectivity test is **not** a synthetic payment forward or proof of verification.
- Fix: foreground service sends **signed phone heartbeat every 2 minutes** independently of receipt WorkManager, and app while STARTED probes again after >=30s without an attempt; server 401/403 flows through the existing auth interceptor to Revoked StateFlow and immediately renders Disconnected without app restart. No client-only spoofed online state.
- Web phone health thresholds align with 15-minute WorkManager fallback: online while last heartbeat <20min, delayed 20–45min, offline >=45min. Actual missing permissions and revoke states take precedence. A notification is not counted as proof of server connectivity.
- Phase 4 empty/zero retained SMS history hero now shows ৳0 (but source unavailable must still show unknown, never fake a zero).
- Android 15 foreground dataSync restrictions and OEM battery constraints still apply; no claim of eternal FGS life. WorkManager keeps durable retry support.
- CI on EC Education fork runs Android assembleDebug + unit tests plus targeted Node source/behaviour checks; unrelated Go/Next.js/Docker checks skipped. The CI-skip workflow is fork-only and MUST NOT be copied upstream.
- Screenshots at 360dp/412dp and live Samsung/device SMS delivery remain pending owner testing; neither is claimed pass.

### Phase 5 CI and delivery evidence (2026-10-17)
- EC Education fork [Android + targeted contract CI](https://github.com/easyeducation556644-ux/ekmivo/actions/runs/39050833184): **SUCCESS** after fixing a missing Settings import. `assembleDebug` and `testDebugUnitTest` passed; focused heartbeat/status/settings assertions passed. Unrelated Go/Web full pipeline and Docker builds deliberately skipped; fork-specific CI exclusions are NOT promoted.
- Debug APK (fork artifact #12108150268) size 43,259,703 bytes; sha256 `30d9afd1e9b2f1b78d7b93acd1cc682d6c670c41bba59def691fa32d31a252b6`.
- The production web deployment and real Samsung service running with the screen off are **not verified**. System-permitted background work cannot be guaranteed by a persistent notification alone. Owner will verify actual app/web status changes and 360dp/412dp reference screenshot match.
- Local app Disconnect only clears this handset when the encrypted pending queue is empty; merchant must also remove the entry on the dashboard. There is no signed handset self-revoke endpoint in the existing backend, and the app never claims remote revocation.

## Phase 6 — hidden Inbox groundwork, shared header and screenshot QA (2026-10-17)
- Source: Phase 6 section of `docs/design/briofold-phase-prompts.md`. No visible Inbox tab, no fake chats, no fake financial/SMS sender records.
- User screenshot correction: Live and Settings now have **one shared top BriofoldBrandHeader** with identical EN/BN switcher. Removed Settings duplicate logo/header and retained its one page title. Live status badge is deliberately placed at the upper-right of the pulse ring (not random during recomposition); 136dp ring and 112dp core preserved; "Forwarded in history" wraps to two lines in English and Bangla.
- Future Inbox types/interfaces in `apps/mobile/app/src/main/java/com/briofold/mobile/inbox`: thread/message/state model, repository interface, disabled repository/route and `inboxEnabled=false`; hidden `Tab.INBOX` branch cannot be selected from the two-tab nav. No new API or server behavior.
- Firebase Messaging service + notification channel + phone-enrollment-scoped token callback/registry added. **Actual FCM is unavailable by design** until a Firebase project config, authenticated token registration endpoint, actual message API and owner approval to enable the flag are supplied. Never manufacture or send any token to an unknown endpoint.
- Build and unit tests include Inbox feature flag/domain tests; screenshot instrumentation sources compile and capture **all five screens** at the emulator's actual dp dimensions in both themes and languages, but comparison is not automated.
- QA checklist: `apps/mobile/PHASE6-QA.md`, including explicit **Samsung screen-off 30-minute** test, dashboard heartbeat, web disconnect, no visible Inbox, queue-safety, and 360dp/412dp EN/BN light/dark captures.
- **Acceptance blocker:** No emulator screenshot captures nor side-by-side comparison against original HTML are available from this session. This phase cannot truthfully be called screenshot-perfect or fully visually accepted until someone runs the tests and compares. Real Samsung device test remains owner-run.
- CI fork: only Android debug build + unit tests + androidTest compilation, plus targeted phase6 contracts. Do NOT promote fork-only workflow gates into masharzy/main.

### Phase 6 tested source and remaining QA (2026-10-17)
- EC Education fork: [CI run 39054599390](https://github.com/easyeducation556644-ux/ekmivo/actions/runs/39054599390) **SUCCESS**; Android `assembleDebug`, `testDebugUnitTest` and `assembleDebugAndroidTest` (instrumentation APK compilation), plus targeted Node header/hidden-Inbox checks, all passed.
- Two earlier runs failed during dependency and duplicate-Settings-header checks; corrected before the successful run. Unrelated Go, Web and Docker jobs deliberately skipped on fork.
- APK artifact ID 12108803647, `briofold-kotlin-debug`; extracted debug APK SHA-256: `41855fec704483d92f09c4694644b39445f8f41b9dcb840df23e1c2da8592d4c`.
- **Not verified:** screenshots actually captured on 360dp/412dp emulators and compared side-by-side against approved HTML, real Samsung 30min screen-off test, actual FCM registration or chat delivery (intentionally disabled), and backend push schema.
- Main repository CI settings preserved unchanged; no backend/web code modified in this phase.

## Android header, two-way phone disconnect and self-updates (2026-10-18)
- Fix: `BriofoldBrandHeader` now uses Android status-bar padding, preventing clipping on Samsung in both Live and Settings.
- Fix: Settings Disconnect first validates Room/SQLite unsent queue, then calls signed `POST /v1/device/phone-disconnect` via the already enrolled P-256 key; only on HTTP 200 does it clear local credentials and stop the foreground service. This requires additive migration `0083_phone_self_revoke.sql` and updated Go API; if unavailable, credentials are kept, avoiding a phantom web-online state.
- Dashboard's existing signed-in merchant revoke remains authoritative, now lists revoked phones with status **Disconnected** and offers **Generate new pairing QR** via the same one-time 8-character/5-minute workflow. Old IDs/codes cannot be reactivated. Visible web polls 10 seconds.
- Android visible lifecycle sends signed status probe every 12 seconds (not gated by last persisted attempt) so dashboard revocation is detected without clearing recent apps. Background FGS remains every 2 minutes with Android OEM delays possible.
- New read-only Go release endpoint `GET /v1/mobile/releases/latest` reads version, HTTPS URL and SHA-256 from environment and returns HTTP 204 when not configured. Android Settings shows **Update now** only when higher version exists; downloads to private external-app folder, verifies SHA-256 and APK package/version, and hands off to Android's installer. **Silent install is not supported** and requires explicit user OS approval; long-lived release signing key and configured release-hosting URL are required for actual upgrades. This debug build uses versionCode 4/versionName 0.2.2.
- Tests: Go release manifest unit tests, focused Node contracts, Kotlin Android assemble/unit tests in EC Education fork. Source-only workflow skip must not be promoted to main.
- Production blockers: run migration in both financial environments, deploy compatible Go API + web, configure release env and host a signed production APK; then verify Samsung screen-on/off and web UI/real install. No claim of completed production rollout before these checks.

### Validation and deployment state (2026-10-18)
- EC Education fork [CI run 39057324210](https://github.com/easyeducation556644-ux/ekmivo/actions/runs/39057324210): Android assembleDebug and testDebugUnitTest **PASS**, targeted Go mobile-release tests and Node signed-disconnect/QR/update contracts **PASS**. Unrelated full Web/Go/Docker checks skipped. The main CI workflow was not changed.
- APK versionCode 4 / v0.2.2, CI artifact 12109299410, SHA-256 `e90bc976cc0813a0552eedc4c6645923dad71c6084d5e315b874ddc8c2a8f7fc`. Debug build is not an update-safe release with a stable signing key.
- `0083_phone_self_revoke.sql` additive SQL function applied in Neon production branch to **ekmivo_sandbox_financial** and **ekmivo_live_financial** databases; both inspected as installed with EXECUTE privileges for `ekmivo_finance_reader`, without modifying existing receipt/payment rows.
- **Not yet verified**: Render Go deployment of this commit, Vercel Web deployment and user Samsung end-to-end revoke tests, exact pixel screenshot comparisons, future real signed release APK hosting and release-environment configuration.

## Env rename (EKMIVO_* -> BRIOFOLD_*)
- Code, workflows and docs now read BRIOFOLD_*. Go services load `internal/envcompat`, which copies a legacy EKMIVO_X into BRIOFOLD_X when the new name is unset (temporary; delete once Render uses new names).
- Auto-webhook signing label is now `briofold:auto-webhook:v1`: every workspace's automatic signing secret CHANGES; receivers must re-copy it from the dashboard.
- Vercel ekmivo-web: BRIOFOLD_SUBSCRIPTION_PAYMENT_ENABLED added; old EKMIVO_ one kept until verified.
- Left on purpose: DB roles/schemas/GUCs (ekmivo_*, ekmivo.*), historical migrations/evidence, github.com/masharzy/ekmivo URLs (until repo rename), GOOGLE_AUTH_ORIGIN (ekmivo-web.vercel.app).
- Needs owner: GitHub Actions secrets rename (BRIOFOLD_ANDROID_KEYSTORE_*), Render envs, Google/Meta settings.

## AI Commerce Core Phase 0 — 2026-11-09 (CI pending)

Fixed sidebar ref rendering through atomic navigation state and added 43 missing CONTROL migrations to the existing checksummed coordinator. Full lint, TypeScript, production build, 208 non-browser contracts and Go migrator tests pass. With owner approval, deleted only archived test-managed-plans-20261016 and created a ready no-compute checkpoint of test-customer-orders-20261108. Applied 43 migrations there; second execution is a checksum-protected no-op (75 ledger rows, all hashes match). No production writes/model change/merge/deploy. Final CI is the remaining seal gate. See docs/evidence/ai-commerce-phase0/README.md and test-catchup.json.

Phase 0 CI follow-up: broad Foundation acceptance exposed existing Inbox/CRM/modal regressions after the original gates passed. Restored same-origin inbox requests, date/keyboard controls, CRM filters/export/follow-up settings/accessibility, operable mapping dialogs and metadata-only reload-safe attachment retries. Updated current-UI acceptance contracts without dropping authorization/privacy/idempotency/value assertions. Linux build/TypeScript, 210 non-browser tests and eight draft/attachment checks pass. Final full CI remains pending; Phase 0 is NOT SEALED. Coordination with Claude partial Phase 1: GitHub issue #164.

## AI Commerce Phase 1 — catalog (2026-11-09) — closed at code level by owner decision, NOT verified end to end (PC and cloud sandbox attempts blocked: disk space / Go egress policy); branch agents/ai-commerce-phase1 (PR #163, stacked on Phase 0 PR #162)
Done: migrations 0228–0232 (catalog columns/search, one write path, scoped API SQL, Woo apply-once table, indexes); Go product API `/v1/products` + dashboard catalog actions + SSRF-safe image fetch + Woo full import and webhook auto-apply; web catalog panel (manual form, CSV/XLSX import with preview, Woo import); `docs/api/products-api.md`. Flags (all off by default): BRIOFOLD_CATALOG_ENABLED, BRIOFOLD_PRODUCT_API_ENABLED, BRIOFOLD_WOO_SYNC_ENABLED.
Verified: CI Go compile and unit tests pass (SSRF, validation, Woo mapping, migration list); web tsc/eslint clean; importer node tests 5/5; Neon test branch rollback checks for upsert/replay/scopes/stock/deactivate/Woo claim; search on 10,000 products p50 11 ms, p95 40 ms (found and fixed a missing index and a non-indexed filter that made it ~900 ms).
Web panel checked in Chrome at 360/412 px against a mocked API (flows pass; no app CSS, no real backend). NOT verified: any end-to-end run (HTTP→DB→storage) or real Woo store; VPS. Next.js CI job fails at PG04 step on browser-suite timeouts (runChannelPolicies etc.), same as Phase 0; not caused by migrations. No Go integration tests against a database were written (only DB-free handler tests).
Decisions: apply-state for Woo notices is a separate table because notices are immutable; CSV importer accepts both the plan's columns and the older whole-paisa columns; images https-only.
Open: inbox product picker + AI reply path still read `inbox_products` (migrations 0135/0202) → do with Phase 3 orchestrator. Needs-web-change: none. Needs owner: set the three flags when ready; a warehouse must exist before stock can be set.
Evidence: docs/evidence/ai-commerce-phase1/README.md.

## AI commerce Phases 2-6 + production readiness (code level, owner decision 2026-11-09)
Owner asked for code-level completion; end-to-end testing is done later by the owner using `docs/testing/ai-commerce-e2e-test-guide.md`.
- Phase 2: `tools/testing/seed-ai-commerce-sandbox.mjs` (+ safety test). Not executed against a DB.
- Phase 3: `ai_tools.go`, migration 0233 (`ai_tool_calls`, `briofold_ai_tool`). Applied and spot-tested on Neon test branch `br-tiny-mouse-b37574ht`.
- Phase 4: migration 0234 (payment_state, claims, settings, order tools, resolve/expire/review functions), `ai_payment_verify.go`. Scenario tested on the test branch (rolled back).
- Phase 5: migration 0235 (customer profile, name sync). Tested on the test branch (rolled back).
- Phase 6: eval scripts + runner (not run). Readiness: flags/allowlist/kill switch/limits, runbook, load test script (not run).
- Owner notifications (0237 + ai_notices.go): paid / COD / payment-review each produce exactly one commerce_ai_notices row and one `order-state` commerce event (feeds the existing notifications badge). The verifier tick drains the outbox: email to verified owner/admin accounts via the receipt-notice SMTP, FCM push to claimed devices; unconfigured channels are recorded as `skipped`, never retried forever (5 attempts → failed). Text carries only the order reference and amount. Covered by TestAICommerceIntegration (once-only, second drain sends nothing, no phone in the mail).
- Owner UI (flag BRIOFOLD_AI_TOOLS_ENABLED on web + API): Settings → AI selling (opt-in, receiving accounts shown as suffix + label only, delivery, COD, bargaining cap, draft expiry, wrong-TrxID limit, handover-above amount; revision-checked, audited) and Orders → Payment review (approve/reject; approving a changed/expired order is refused; buyer gets one "payment verified" message inside the 24 h window). Evidence: runBriofoldAiSellingBrowser in the PG04 settings acceptance (real Next proxy + Go API + Postgres, viewer/origin denial, en/bn, light/dark, 320/412/1440 without overflow).
- Open / not built: see "NOT BUILT" in the test guide (customer drawer, carousels and buttons, image/voice tools, model admin setting, inbox_products switch, payment links).
- Needs-web-change: Settings > AI selling page; review queue + sidebar badge; customer drawer; admin model setting.
- Branch note: Phases 3-6 are stacked on branch `agents/ai-commerce-phase5` (one PR) instead of one PR per phase.

## AI commerce review fixes (2026-11-09)
Review `docs/reviews/ai-commerce-phase2-6-review.md` (4 blockers, 8 high, 10 medium, 7 low) fixed in place in 0233-0235 (never applied to production) plus realm migration 0236.
Verified on Neon test branch `ai-commerce-fixes-test-20261109` (`br-damp-mud-b3c38es3`, created after deleting archived `repeat-payments-guard-20261013` with owner approval).
Open: H3 reverse race needs a realm lock; orders not via `commerce_write`; all UI; Go compile only in CI. Test guide rewritten for Gemini run.

## AI commerce handoff (2026-11-09, branch agents/ai-commerce-phase5, PR #165)
Done and verified locally (real Postgres + Go + Next + browser): tools and payment verification with race tests, exactly-once owner notices (0237), owner settings + payment review API/UI (0238), customer drawer summary/risk/products bought/order deep link (0239). Fixed a live bug: the /api/go proxy never forwarded `view`/`ids`, so the CRM Orders tab crashed and per-customer stats were never sent.

How to verify: `/tmp/pgl/reinit.sh` (fresh local PG16), then `SUITES=runBriofoldAiCommerce,runBriofoldAiSellingBrowser /tmp/pgl/runci.sh`; expect "AI SELLING SETTINGS/REVIEW ... PASS". In CI the same suites run inside the PG04 settings acceptance (phase9 fixture). Web needs `node scripts/sync-tokens.mjs` once (tokens.css is generated).

Remaining, in this order:
1. Admin model setting with one-click rollback (admin design system rules in apps/web/AGENTS.md; inside the existing "AI Credits" admin page, no new sidebar item).
2. Channel features (largest): Messenger generic template / WhatsApp interactive list / website cards with ≤3 buttons; signed button payloads (HMAC, reuse the broadcast offer signing) handled as a customer turn; image product search (product-photos exists); payment links in Both mode via payment_intents; voice/video limits; switch the inbox product picker to commerce_products.
3. Meta Graph customer name fetch + cache; owner merge action for merge_suggestions (nothing auto-merges).
4. Seed product images; run migrations 0233–0239 twice on a Neon test branch (ask the owner before deleting/creating branches); 1,000-customer profile p95 < 300 ms.
5. Evals with Gemini via OpenRouter (key needed from the owner): `evals/bangla-commerce/run-evals.mjs`.

### AI commerce continuation — shop assistant model
- Added the AI Credits model selector and rollback, append-only model revisions and audit events, and the AI selling worker override.
- Assumption: only models with published tariffs are selectable. The first rollback restores the existing default selection behavior.
- Enable `BRIOFOLD_AI_MODEL_SETTING_ENABLED=true` on the web and Go services after migration 0240 is available. The worker uses the override for AI selling jobs.
- Verification: Go vet/tests, web token sync/lint/TypeScript, and the admin design check passed. Isolated PostgreSQL 16 PG04 passed with 796 assertions, including `TestAICommerceIntegration/shop_assistant_model_version_and_rollback` and `runBriofoldShopAssistantModelBrowser` (English/Bangla, light/dark, 320/412/1440, HTTP 403, save/rollback/audit). Channel features, customer identity, and seed/performance work remain open.

### AI commerce continuation — channel features
- Implemented AI catalog cards for Messenger, Instagram, WhatsApp and the website widget. Unsupported transports receive text. Product buttons expire after 30 minutes and HMAC-bind the action, variant, workspace and thread. Meta callback storage redacts the button capability.
- The worker reuses product-photo fingerprints and scoped catalog search for customer photos. AI selling hands voice/video to staff before downloading or processing them. The web inbox picker reads commerce products and keeps send authorization and idempotency.
- Both-mode checkout uses existing payment intents and the exact draft expiry. The order is held while checkout is payable. The URL is derived at delivery and never written to the inbox or model context. Authoritative financial completion verifies the order. Assumption: reserve stock for 15 minutes after expiry for matching lag, then send later receipts to owner review.
- Enable `BRIOFOLD_AI_CHANNEL_COMMERCE_ENABLED=true` with `BRIOFOLD_AI_TOOLS_ENABLED=true` on Go after migrations 0241–0244. Migration 0243 belongs to the financial realms.
- Evidence: PostgreSQL 16 `TestAICommerceIntegration` passed, including scoped photo and picker, signed Meta postbacks, and receipt-to-order checkout settlement. `TestAIChannelProductButtonsRejectTamperExpiryAndForeignScope`, `TestAIChannelProductCardsProviderLimitsAndFlagOffFallback`, and `TestAICommerceVoiceAndVideoHandedOverBeforeDownload` passed. The website widget browser suite passed across both languages/themes and 320/412/1440. Go vet/tests and web lint/TypeScript passed.

### AI commerce continuation — customer identity
- `BRIOFOLD_CUSTOMER_IDENTITY_ENABLED=true` enables Messenger/Instagram Graph names and owner-only merges from the drawer. Names cache for 24 hours, with a shared 20-request/minute budget and exponential retries after failure. Failed lookups preserve names. Manual CRM renames and merged records are excluded from automatic name changes.
- Assumption: same-phone matches are suggestions, and the existing shared verified identity requirement still applies to a merge. Confirmation is explicit, and orders, sources and prior activity remain accessible from the canonical surviving profile.
- Evidence: PostgreSQL 16 `TestAICommerceIntegration/Meta_customer_name_cache_retries_and_owner_merge_preserves_records`, `TestMetaInstagramCustomerNameUsesBoundCredential`, and `runBriofoldAiSellingBrowser` passed. Browser exercised owner confirmation, viewer HTTP 403 and English/Bangla light/dark layouts at 320/412/1440. Migration 0245 reapplication and Go/web checks passed.

### AI commerce — verification and item 4 (2026-11-09, Opus)
- Reviewed GPT's items 1–3 by running them. Fixed a privacy regression: 0245's merged-history read returned customer event `detail` to viewers. 0246 restores the 0189/0208 contract.
- Fixed the AI fixtures for the payments plan gates the full CI chain enforces: an active unpublished plan, plus the per-transaction realm plan snapshot.
- Item 4:
  - `SeedCatalogImages` / `cmd/seed-product-images` store generated PNGs exactly like owner uploads (private storage, media row, image list, photo index). Running them twice is a no-op.
  - Profile p95 with 1,000 customers and 3,000 orders: 1.2–1.9 ms (limit 300 ms).
- CI (8c4c412): every AI suite passes in the full chain: TestAICommerceIntegration, runBriofoldAiSellingBrowser, runBriofoldShopAssistantModelBrowser, runBriofoldCustomers.
- Still failing, and failing identically on the base branch agents/ai-commerce-phase1 (not caused by this PR): runBriofoldChannelExtensions, runBriofoldCommerce, runBriofoldInboxDrafts, runBriofoldKeyLifecycle, runBriofoldPhase9Browser, runChannelPolicies, runMemberChannelScopes, runSavedReplySequences, runWooWebhookSources.
- Open:
  - Apply 0233–0246 twice on the Neon test branch br-damp-mud-b3c38es3. This cloud workspace cannot reach Neon hosts; run financial-migrate from a machine that can.
  - Gemini evals (needs an OpenRouter key).
  - Fix the 9 base-branch suite failures before merging the stack.

## AI commerce production rollout — 2026-11-09

**Partial: privileged API activation and production verification pending.**

- Owner reported production migrations 0233–0246 applied to control and live/sandbox finance, including the prerequisite catch-up, and web live at 15eac98.
- Built Linux API from exact source 15eac9816404df435c3d85b67a7b6c04e33da24b. The env compatibility tests passed. Uploaded binary SHA-256: 4db3550c7aa11804d24541a1588d9c06b7052919cab4459bd97734fd847c1639.
- Staged the repository's Compose image switch and health rollback under /opt/briofold/release-15eac98. Last observed Compose API image was avatar-media-989c9ac4. Deploy time and ten-minute health/log observation remain pending because SSH sudo requires the owner terminal.
- Owner command: sudo bash /opt/briofold/release-15eac98/deploy.sh && sudo bash /opt/briofold/release-15eac98/verify.sh
- Owner-shop page checks and Vercel/Go error review pending. Go stages 1–4 and the Vercel env stage have not started. No flag edits or rollbacks.
- AI provider, private S3, SMTP, FCM and Meta secret presence checks pending. No secrets created or rotated.
- Owner-shop settings, Messenger order, stock, payment verification/review, notices and model rollback smoke tests pending. No order reference yet.

### Production health gate — 2026-11-09

- Owner terminal confirmed running revision 15eac9816404df435c3d85b67a7b6c04e33da24b and binary checksum. Container started at 22:33:34 Bangladesh time. Startup health passed after an initial connection reset.
- Owner waived the ten-minute wait and requested direct testing. The ten-minute log result was not verified.
- Overview rendered with data. Orders, Products, Customers, Payments, Reports and Settings opened. Inbox opened but its settled data state was not verified.
- STOP: the customer drawer opened for a UI Test customer in the Briofold shop. The Orders tab reported “Orders could not be loaded.” Cause and Go/Vercel log review remain unverified.
- All flag stages, secret presence checks and live commerce smoke tests remain pending. No flag changes, rollback, or test order.

### AI commerce rollout — production SQL prerequisite check, 2026-11-09

- API revision 15eac9816404df435c3d85b67a7b6c04e33da24b and running binary verified. Started 22:33:34 Bangladesh time and passed startup health. The ten-minute verifier subsequently reported 3 Go log error indicators.
- Owner CRM profile request returned HTTP 503. Body: {"error":{"code":"FINANCIAL_SERVICE_UNAVAILABLE","correlation_id":"6e01c87a220fcaa50c603d57","message":"A required service is unavailable."}}
- Owner's filtered Go logs show repeated sqlstate=42883 routine=ParseFuncOrColumn table=. The filter drops timestamps, so individual lines cannot be attributed to the request correlation ID.
- Read-only catalog check as the configured API projection role on its VPS control database ekmivo confirmed briofold_customer_profile(uuid,text,uuid,uuid), briofold_customer_products(uuid,text,uuid,uuid), and briofold_ai_tool absent. The drawer calls the first two. The missing AI tool is an independent stage-1 prerequisite, regardless of the owner's waiver for the drawer.
- Vercel production log counts showed one error entry each on /dashboard and /inbox in the inspected 30-minute window. They were not matched to the CRM correlation ID.
- Stopped before Go stage 1. Go stages 2–4 and Vercel env/redeploy remain pending. No flags, migrations or drawer code changed. No rollback required. AI provider, S3, SMTP, FCM and Meta secret presence checks and the owner-shop smoke test remain pending. No order reference.

### VPS AI commerce migration and post-migration checks — 2026-11-09

- VPS Postgres targets: control/auth ekmivo, finance ekmivo_live_financial and ekmivo_sandbox_financial.
- Private custom-format backups in /opt/briofold/backups/ai-commerce-15eac98.JfzWYb: ekmivo.dump 1829731 bytes, ekmivo_sandbox_financial.dump 4887933 bytes, ekmivo_live_financial.dump 5126591 bytes. Archive listing and SHA-256 checks passed.
- Reconciled eight pre-existing inbox schema changes (0219–0226) in the ledger after comparing function bodies, grants, Telegram capabilities and realtime triggers. The first coordinator run stopped at 0069 checksum mismatch. Windows archive line endings caused it. The retry matched pinned LF/CRLF bytes to existing ledger hashes without changing those hashes.
- Pinned 15eac98 coordinator completed at 23:34:34 Bangladesh time. Control pending migrations 0227–0246 excluding 0236/0243 were applied. 0236/0243 ran in each finance realm. pg236_ai_receipt exists in both.
- Five requested control functions exist with runtime EXECUTE. briofold_ai_selling_on exists and has no direct runtime grant by design (0234 explicitly revokes it). Its live SECURITY DEFINER caller is owned by ekmivo_owner and that owner has EXECUTE.
- The same test customer Orders tab rendered its order summary and normal empty state. Overview, Inbox, Orders, Products, Customers, Payments, Reports and Settings opened without the checked page error messages. API health HTTP 200. Post-migration Go log gate pending. Vercel recent error count included /settings/knowledge, not attributed to the drawer.
- Stage 1 runner staged, with post-migration Go log precheck and stage-specific rollback. No flags enabled yet. Stages 2–4, Vercel redeploy, secret checks and live order/payment/notice/model smoke test pending. No restore or order reference.

## AI commerce state sync (step 0 of the production-ready plan) — 2026-11-14

Read-only audit of the repo. Nothing on the VPS, Vercel or any database was read or changed.

- Code: PR #166 (ai-payments-v2) and PR #167 (docs) are merged to `main` (`09bd9122`). The owner reported the last API deploy from `672d0dfa`; that commit is an ancestor of `main` and differs from it only in four docs files. Not verified on the VPS which commit is running.
- CI on `672d0dfa`: Go compile and unit tests, Next.js lint/build and isolated PostgreSQL smoke, PG04 Docker builds, Android build and tests, Phase 7 jobs: all success.
- Migrations: latest is 0253. The next new migration is **0254**.
- No unmerged code branches from 2026-11-08 onward (only old diagnostic branches).
- This file had no entry for 2026-11-10 to 2026-11-14; `docs/AI-HANDOFF.md` sections 5 to 8 describe that work.

### v2 plan section 15 checklist (code reading, no screenshots exist yet)

| # | Check | State |
|---|---|---|
| 1 | Shop name | In code: `briofold_ai_business_facts` (0251), flag `BRIOFOLD_AI_COMMERCE_V2_ENABLED`. No evidence |
| 2 | "Potato in stock?" | Live `search_products` when AI selling is on. Root-cause write-up from v2 section 1 missing. Partial |
| 3 | Order taking | In code; owner reports a real ৳230 order. No screenshot |
| 4 | Service plans | Not built: no product/service type, no plan table; the Settings → AI list still exists |
| 5 | Service order without address | Not built |
| 6 | Coupon check | `check_coupon` tool exists (0234); no shop coupon UI, no product/service scope. Partial |
| 7 | Product photo | Fingerprint + cards only (0241–0242); photos flag and `PRIVATE_S3_*` reportedly unset; no embedding/pgvector. Not working |
| 8 | Unclear photo/video asks | Not built: video goes to a human |
| 9 | Price Save shows next reply | Tools read live, so expected by design. No evidence |
| 10 | Instructions Save = live | Not built: Draft/Publish still in `ai-studio.tsx` |
| 11 | AI selling off still shows products | Not built: the off path still reads the old list |

Also still open from v2: warehouse required for stock, Needs-a-human is a card list not a table, receiving number masked for the owner, variant redesign.

### Facts for step 1
- The model input bound is data, not code: `briofold_ai_tariff_versions.terms->>'max_input_tokens'` (Admin → AI tariffs). Raising it to 32,000 changes production data and needs the owner's permission.
- AI selling reads `QWEN_API_KEY` / `OPENROUTER_API_KEY` from the admin channel config in the database (`channel_platform.go`, `studio_execution.go`), not from env. Only the older `ai_execution.go` path reads `OPENROUTER_API_KEY` from env.
- The midnight permission error has no source found in the repo; it needs the VPS log.

### Next (step 1, without R2)
1. Confirm the running API commit on the VPS (read-only command).
2. Generic deploy script for any `main` commit, with dry run.
3. Midnight permission error: find cause from the log, fix in migration 0254.
4. Input bound 32,000 (owner permission).
5. Daily owner summary behind a flag.

### VPS check — 2026-11-14 20:35
- Running API: image `briofold-api:payments-v2-672d0dfa`, label revision `672d0dfa422ba97ad29266077e360747b2ddaa6b`, started 2026-11-14 04:48 UTC. Ancestor of `main`; code identical to `main`. Step 1 "production runs from a main commit": done.
- API container env (names only): set: `BRIOFOLD_AI_CHANNEL_COMMERCE_ENABLED`, `BRIOFOLD_AI_COMMERCE_V2_ENABLED`, `BRIOFOLD_AI_LATE_SMS_REVIEW_ENABLED`, `BRIOFOLD_AI_MODEL_SETTING_ENABLED`, `BRIOFOLD_AI_ORDER_MEMORY_ENABLED`, `BRIOFOLD_AI_PAYMENTS_V2_ENABLED`, `BRIOFOLD_AI_PAYMENT_VERIFY_ENABLED`, `BRIOFOLD_AI_RUNTIME_ENABLED`, `BRIOFOLD_AI_TOOLS_ENABLED`, `BRIOFOLD_BROADCAST_DISPATCH_ENABLED`, `BRIOFOLD_COMMENTS_ENABLED`, `BRIOFOLD_COMMENT_DELIVERY_ENABLED`, `BRIOFOLD_CUSTOMER_IDENTITY_ENABLED`, `BRIOFOLD_GROWTH_CONSENT_ENABLED` (all true).
- Not set: `BRIOFOLD_CATALOG_ENABLED`, `BRIOFOLD_PRODUCT_PHOTOS_ENABLED`, `PRIVATE_S3_*`, `PG08_SMTP_*`, `INBOX_FCM_CREDENTIALS_FILE`, `OPENROUTER_API_KEY` (env).
- Consequence: owner email and push notices (0237) are recorded as `skipped`; the daily summary in step 1 cannot reach the owner until SMTP or FCM is set.

### Production migration ledger — 2026-11-14 20:45 (owner-run read-only query)
- Control `dashboard_reference_migrations`: 101 rows. Ledger rows from 0240 on: 0240, 0241, 0242, 0244, 0245, 0246, then **six files that do not exist in the repo**: `0247_briofold_catalog_kind_stock.sql`, `0248_briofold_ai_business_facts.sql`, `0249_briofold_catalog_spelling.sql`, `0250_briofold_ai_order_address.sql`, `0251_briofold_ai_order_memory.sql`, `0252_briofold_ai_late_sms_review.sql`. These were applied on the VPS through the coordinator and never pushed (same incident as `docs/recovered/vps-2026-11-10/`). Their contents are unknown; only function bodies captured in `control-functions.sql` / migration 0251 are recovered.
- The repo's own 0247–0253 (payments v2) are **not** in the ledger: `ai-payments-v2.sh` applied them with psql directly.
- Live and sandbox finance ledgers: 20 rows each, last `0243`. Repo `0248_briofold_ai_receipts_by_payer.sql` is not recorded there.
- Consequence: the v2 section 15 table above is based on the repo only. Production schema may differ (for example `catalog_kind_stock` may add a product/service kind; unverified). No deploy-script or migration work until the six files are recovered and compared.

Owner decision 2026-11-14: daily AI summary is shown in the dashboard only (no email/push for now). Each shop owner sees their own shop; the platform admin sees all shops in Admin.

## Stabilize: production equals main — 2026-11-15

- Released `51b0a04a8715659792cbe722561cb717c7c0aa84` with `deploy/vps/release.sh` (first use). Dry run first: baseline
  check passed (520 / 213 / 216 functions), plan listed exactly control 0247, 0249–0254 and live/sandbox 0248, 0255.
- Release: verified dumps `backup/*-pre-release-51b0a04a-20261115-053940.dump` (2385 / 895 / 914 objects);
  migrations recorded with functions unchanged; API `briofold-api:release-51b0a04a`, revision label equals the
  commit, restarts 0, health 200, API errors since start 0.
- Ledgers now: control 108 (last 0254), live 22 and sandbox 22 (last 0255).
- What made this possible: 0254/0255 carry every production-only object and function source (no-op on production,
  proven on schema-only copies); the coordinator accepts CRLF-recorded checksums (0219–0226) and has a plan-only mode.
- Still open: 24 h log watch; owner smoke test (Messenger, Orders page); `_retest_backup_*` tables and the open
  Postgres port are recorded in the runbook as known items. Every future release goes through `release.sh` only.

## Checkout: new "Official" (Gateway) theme — 2026-11-15

- Added a new checkout theme **`gateway`** (label "Official"), a cleaner/flatter variant of the per-wallet
  Official family. The old `official` theme keeps its key but is **relabelled "Classic"** in the editor; no data
  migration (merchants' saved `official` keeps working, only the display name changed).
- Behind feature flag **`BRIOFOLD_CHECKOUT_GATEWAY_THEME_ENABLED`** (web). Flag off → the theme picker does not
  offer "Official"/`gateway` (same env pattern as `BRIOFOLD_PATHAO_ENABLED`); a merchant who already saved it keeps
  seeing it. The customer renderer always supports the key, so no checkout breaks if the flag flips off.
- Files: `lib/checkout-theme.ts` (+`gateway` in `checkoutThemes`), `components/themed-checkout.tsx` (official family
  now includes gateway; adds `of-gw` class, `data-step`, a per-wallet "not an official … page" disclaimer, and red
  Nagad `--pc` inline), `components/themed-checkout.css` (new `.of-gw` block — flat header, stacked tiles, coloured
  body on payer/waiting, flat success), `components/checkout-themes.tsx` (relabel + new entry, flag prop
  `gatewayTheme`, picker/dock gating, reworded hint + bn), `components/dashboard-content.tsx` (passes the flag),
  `lib/checkout-preview.ts` (editor-preview iframe mirrors `of-gw` CSS + renders `gateway`; red Nagad).
- Evidence: `scripts/checkout-default-theme.test.mjs` passes (2/2) under node --test. Rendered the real
  `themed-checkout.css` with the actual renderer DOM for all steps × bKash/Nagad/Rocket, and rendered the actual
  `checkoutPreviewHTML` iframe with a `gateway` config — both look correct, Nagad red, Rocket purple, no JS errors.
  Could NOT run `next build`/`tsc` here (no node_modules; package installs blocked by network) — needs a CI/local
  typecheck + build before merge.
- Decisions: new key `gateway`; old label "Classic"; flag name above; timer change is out of scope (handled by the
  owner's other agent). The payment timer the owner saw as "14 min" was only the standalone HTML preview's mock; the
  real window is backend/config-driven (`draft_expiry_hours`, default 24h), not a frontend constant.
- Open / needs-web-change: editor preview omits the "not official" disclaimer line (kept out of the fragile inlined
  string; it IS on the real checkout). Set `BRIOFOLD_CHECKOUT_GATEWAY_THEME_ENABLED=true` on web to expose the theme.

## Services page and AI selling fixes (0257) — 2026-11-15, PR #183 (main 99c2635), baseline PR #184
- Done: Services under Products in the merchant dashboard (service + plans: name, price, duration, includes; DB `commerce_products.kind='service'`).
- Done behind `BRIOFOLD_AI_SELLING_FIXES_ENABLED` (Go) and migration 0257 (SQL, applies to everyone on release):
  no second order after "ha confirm" (`order_already_placed`), human-like bargaining ladder (quarter of the allowed discount per round,
  near offer accepted from round 2, `final_offer` only at the floor), `*_bdt` amounts (no paisa mistakes), out-of-stock items still found,
  Bengali/Banglish search (`commerce_bn_latin`, inline synonyms), Messenger text + button template (text no longer dropped),
  one holding message when a job goes to review, read-only tools in the dashboard test chat, model override for all jobs,
  order-button turns do not switch the reply language to English.
- Evidence: PR #183 CI green (TestAICommerceIntegration incl. 0257 subtest, TestAIButtonTurnLanguage); AI Lab run 43727108325,
  DeepSeek v4.1 flash, 14 scenarios, 1 repeat: fixes arm 14/14, production flags 13/14 (order-button reply in English).
  Migration applied twice as `ekmivo_owner` on a production copy; expected baseline = PR #184 (8 changed, 3 new functions).
- Open: release + flag on (owner), merge #184 after release, Messenger check by owner, more lab repeats.
- Later: image embedding search, R2 backups, voice transcript, offline/home services.

## AI Bot "in development" for new businesses — 2026-11-15 (owner decision)
- New businesses cannot choose AI or Both (registration setup and business list); AI cannot be switched on for a
  business that does not have it. Businesses that already have AI or Both keep it. Payment Gateway unchanged.
- UI: AI and Both stay visible with a yellow "In development / ডেভেলপমেন্টে আছে" badge, not selectable.
- Server guards in the three actions (onboarding services step, create business x2, product toggle).
- `BRIOFOLD_AI_SIGNUP_OPEN=true` (web) restores the old behaviour. Default is closed (owner wants it closed now).
- Known limit: a business that already has AI and turns it off cannot turn it back on while this is closed.

## Platform work — 2026-11-16
- Done (merged, live on Vercel):
  - /developers API base URL (Vercel env `NEXT_PUBLIC_DEVELOPER_API_ORIGIN`).
  - Pricing v3 (#194, #195), status and forgot-password redesign (#192).
  - Google login: `GOOGLE_AUTH_ORIGIN` set to https://briofold.tech; 42501 on `FOR UPDATE OF g` fixed (#202).
    Diagnostics: #199, #201.
- Released on the VPS (5f2abe2, then 5f73b4b):
  - 0259 free AI credit.
  - 0260 free-credit amount set by Super Admin (#197).
  - 0261 SMS Recheck for phone-forwarded SMS (#198).
  - 0262 any https Redirect URL behind `BRIOFOLD_ANY_RETURN_URL_ENABLED` (#200).
  - Baselines: #197 (after 0259), #203 (after 5f73b4b, open).
- Flags being switched on by the owner: `BRIOFOLD_SERVICE_STATUS_ENABLED`, `BRIOFOLD_AI_FREE_CREDIT_ENABLED`,
  `BRIOFOLD_AI_TOPUPS_ENABLED`, `BRIOFOLD_ANY_RETURN_URL_ENABLED`. After that, Vercel needs
  `BRIOFOLD_AI_FREE_CREDIT_ENABLED` and `BRIOFOLD_AI_TOPUPS_ENABLED` set to true.
- Decisions:
  - AI credit is a taka balance; the actual cost of each reply and search is deducted.
  - Minimum recharge ৳20. Free credit is given once per business and once per person; Super Admin sets the amount.
  - Yearly discount is set per plan in admin.
  - The owner publishes offers himself. Pricing goes straight to checkout only for published offers.
  - "Both" = one order with two items (plan + recharge).
  - Dashboard pages follow the dashboard design, not the public pages.
- Open:
  - AI statement grouped per reply (#204).
  - Billing & usage redesign.
  - Plan + recharge in one order.
  - Teach AI from inbox 👍/👎 (later, owner).

## Offline SMS phone: checkout is not refused — 2026-11-22 (owner decision), step 1 of 4
- Owner: when the shop's SMS phone is offline, checkout creation and the customer's number step were refused
  (`live source unavailable` / `receiving route not available`). Must never be refused; the customer pays and
  either the SMS verifies later or the shop checks a receipt by hand.
- "Offline" today = no heartbeat from the Android app's background service (sent every 2 min while it runs) for
  20 min (phone) or 5 min (old device). It is not "last time the app was opened"; it stops when Android kills the
  background service.
- 0264 (both financial realms): `briofold_offline_checkout()` reads the per-connection setting
  `briofold.offline_checkout`; the heartbeat checks in briofold_payment_intent_insert, pg10_lock_route,
  pg98_lock_account, pg10_public_payment_sources and pg10_checkout_view (lists only) become
  `(<check> OR briofold_offline_checkout())`. `source_online` and the checkout's `online` stay honest.
  Safe to run twice; stops if a function text is not the expected one.
- API: `BRIOFOLD_OFFLINE_CHECKOUT_ENABLED=true` adds the setting to the live pool and offers offline accounts.
  Flag off = old behaviour. Startup log says whether it is active.
- Evidence: 0264 applied twice on Postgres 16 against the real function texts (2+4+2+2+2 checks patched, the
  `online` statement unchanged); `TestOfflineCheckoutFlagOffersOfflineAccount`; `offline-phone-checkout.test.mjs`.
- Release note: changes 5 production functions, so the release needs a DB-change run and a new baseline.
- Next: step 2 checkout notice + TrxID/receipt upload (R2, 30-day expiry); step 3 dashboard review with badge;
  step 4 approve adds the payment to transactions; a late SMS still verifies a checkout that has a receipt.

## Neon copy of production — 2026-11-23 (owner request)
- Neon project "Briofold VPS copy" (`dawn-surf-32920773`, ap-southeast-1, Postgres 17) created for a read copy of
  the three VPS databases, so agents can inspect and verify without touching production.
- `deploy/vps/neon-copy.sh`: pg_dump on the VPS (read only), restore into `<db>__next` on Neon, check table and
  function counts, swap in. `--install-cron` refreshes hourly. Neon has no superuser/BYPASSRLS, so objects are
  owned by neondb_owner and FORCE RLS is turned off on the copy (list in `neon_copy.forced_rls`).
- Evidence: local Postgres 16 test with a non-superuser restore role: grants and RLS kept, 500/500 rows readable
  after the FORCE RLS step, rename swap works.
- Not done: moving the API to Render or production to Neon (needs owner decision: cost, cutover).
- 2026-11-23: Neon copy running (hourly cron on the VPS, first run 02:25 UTC: 179/63/65 tables and 528/213/216
  functions equal to the VPS). Closed #151 and #158: their grants are already in production (checked on the copy).
  0264 applied on a Neon branch of the production copy (`test-0264`): 2+4+2+2+2 checks patched as expected.
  `set-flag.sh` accepts BRIOFOLD_OFFLINE_CHECKOUT_ENABLED.

## Payment proofs on the checkout — 2026-11-23, step 2 of 4 (flag BRIOFOLD_PAYMENT_PROOFS_ENABLED)
- 0265 (both financial realms): `briofold_payment_proofs`, one row per checkout (TrxID, up to 5 photo keys, state,
  seen_at for the dashboard badge). `briofold_proof_submit` refuses completed/cancelled checkouts, accepts expired
  ones, never touches payment state or amounts. `briofold_proof_public` for the page.
- API: GET/POST `/v1/public/checkout/{token}/proof`, POST `.../proof/image` (JPEG/PNG ≤ 8 MB, decoded and re-encoded
  as JPEG, stored in R2 under `payment-proofs/`). Flag off = 404.
- Checkout (both themes): amber notice when the SMS phone is offline; after 1 minute of waiting a second notice;
  TrxID box and multi-photo upload always shown while waiting and after expiry. Photos shrunk to ≤1600 px JPEG
  in the browser (Vercel request limit).
- `deploy/vps/set-r2.sh` puts R2 settings from /opt/briofold/r2.env on the API.
- Evidence: 0265 on the Neon production copy branch `test-0264`: submit on an expired checkout works, TrxID
  normalised, completed/cancelled refused (P6808), bad TrxID/key/empty refused (22023);
  `TestCleanProofImageReencodesAndRejects`, `TestPaymentProofsFlagOffIsNotFound`, `payment-proofs.test.mjs`.
- Owner: R2 bucket + API token + lifecycle rule (delete `payment-proofs/` after 30 days).
- Next: step 3 dashboard review with badge; step 4 approve adds the payment; late SMS verifies a proof checkout.

## SMS same-minute match — 2026-11-23 (owner approved), 0266
- Bug: minute-precision SMS time (20:25 → 20:25:00) was compared with the second the number was entered
  (20:25:16); payments made in that minute never matched. Production: two ৳99 on 17 Nov. End side likewise.
- 0266: `briofold_sms_window_start()`; 17 checks in 6 functions (incl. the financial_verify_payment_fields
  trigger) now accept the number's minute and the last minute. Second-precision unchanged; matched SMS are never
  matched again.
- Evidence: on the Neon production copy branch the 17 Nov 20:25 SMS now matches its attempt (all five checks
  true); no other attempt matches.

## Nagad "Money Received" SMS rule — 2026-11-25, behind BRIOFOLD_NAGAD_MONEY_RECEIVED_ENABLED (default off)
- Why: Nagad SMS were not verifying while bKash did. The only Nagad grammar (`builtin-nagad-received-v1`,
  "You have received Tk… Current Balance… TxnID… Date:") uses the same sample TxnID, number and time as the bKash
  test, so it looks derived from the bKash text, never from a consented real Nagad SMS (MANUAL-VERIFICATION still
  lists real samples as open). The phone forwarder already accepts "Money Received. Amount: Tk… Sender:…" (see
  `phone_forward_test.go`), but no parser rule recognised it, so it stayed unmatched.
- New rule `builtin-nagad-money-received-v1` (Amount / Sender / optional Ref / TxnID / Balance / dd/mm/yyyy hh:mm),
  whitespace-tolerant (one line or one field per line), anchored, balance opaque. Flag off = exactly the old two rules.
- `ParserRule.AmountGrouping` (opt-in per rule, default false): strict thousands separators in the amount
  ("1,250.50", lakh "1,00,000.00"). Only the new Nagad rule turns it on. bKash/old Nagad rules still reject commas.
- `set-flag.sh` accepts the flag. The flag is read at API start (registry built once): use set-flag.sh.
- Evidence: 7 new `checkout` tests + 2 new `deviceevidence` tests, run in an isolated module with Go 1.24 (the repo
  needs Go 1.27, not installable in the cloud session) together with the existing builtin and parser tests: all pass.
  NOT run: the full `checkout` package, CI, any database test.
- NOT verified against a real Nagad SMS. The grammar comes from PipraPay's public Nagad template. Before turning the
  flag on in production: send one real Nagad payment, read its text (phone), and compare with the rule.
- Open question for the owner: bKash/old-Nagad amounts at or above 1,000 may arrive as "1,000.00"; those rules reject
  commas, so such payments would stay unmatched. Needs one real bKash SMS of ≥ ৳1,000 to confirm.

## Field-based ("flex") SMS parser for bKash and Nagad — 2026-11-25, behind BRIOFOLD_SMS_FLEX_ENABLED (default off)
- Why: the strict rules match one exact sentence, so any wording change in a real provider SMS misses it, and real
  samples are hard to collect. The sender is already known, so the receipt is now read by fields, not by sentence.
- `ParserRule.Flex` (deviceevidence/flex.go): sender fixed by the caller; `Incoming` must match, `Reject` (outgoing,
  OTP, failed, cash out, refund, ...) must not; Fee/Balance figures are removed; then exactly ONE distinct Tk amount
  (commas ok), ONE mobile number, ONE TrxID/TxnID/Transaction ID and ONE date-time must remain. Missing or ambiguous
  = error = kept for review, never paid. The parser extracts only; the five-field match stays in the database.
- Flag on: `builtinSMSRules()` returns ONE flex rule per source (bKash, NAGAD) INSTEAD of the strict rules (and the
  Nagad Money Received rule), because the phone path treats two rules that both parse one SMS as a conflict. Tests
  prove every strict sample still parses identically, plus bKash Cash In / "received payment", Nagad "Money
  Received", comma and lakh amounts, seconds, dd-mm-yyyy, ISO and 12-hour times, reordered fields, multi-line.
- `ParserRule.RoutePattern()` gives the phone a lookahead prefilter for flex rules (used in receipt_pipeline.go and
  physical_devices.go). Not verified on a device: check the Android regex engine accepts it.
- Fail-closed choices: the number after "from"/"Sender" is the payer even if another number appears; with no label the
  SMS must hold exactly one number. Two labelled payers, two amounts, two ids or two times go to review.
- NOT covered: Rocket (PipraPay's Rocket SMS masks the payer, so the payer match cannot work), Upay/Tap/Cellfin/...
  (need provider allowlist migrations), SMS with no time. Android `likelyPayment` still needs "received"/"cash in".
- Evidence: 6 new flex tests plus the existing builtin/parser tests pass in an isolated Go 1.24 module. NOT run:
  full checkout package, CI, DB, device. NOT verified on real SMS.
- Update 2026-11-26 (owner decisions): (1) an SMS with NO date-time uses the time the phone observed it
  (`observed_at`, truncated to the minute): `ParserRule.TimeFromObserved` + `ParseObserved`, used only by
  phone_forward.go and only when the observed time is within -24h/+5min of server time; an SMS time always wins,
  two times fail, strict rules ignore it. Not persisted anywhere: the audit row cannot yet tell the two apart.
  (2) Amount is found by structure, not by the word "Tk": currency marker before or after the figure (Tk, Tk.,
  Tk:, BDT, ৳, taka, টাকা) or an "Amount" label; Fee/Balance figures removed first; TxID/TrxID/TxnID labels.
  (3) Rocket stays out: its SMS masks the payer. Bengali wording and Bengali digits are guesses, untested on real SMS.
  Evidence: all 14 PipraPay-derived samples (bKash personal/cash in/merchant, Nagad personal/cash in, Upay, Tap,
  CellFin, OK Wallet, mCash, Pathao Pay, taka-word forms) parse in an isolated Go 1.24 module; Rocket correctly fails.
  Only bKash and NAGAD have flex rules in the product; the other providers need allowlist migrations and an
  Android release (the Android and server pre-gates still require "received"/"tk " words).
- Update 2026-11-26 (Rocket): flex flag now also adds `builtin-rocket-flex-v1` (source "Rocket"). A Rocket SMS with the
  payer written out in full parses; the real masked one (`A/C:01826*****6`) still stays unmatched. Rocket's real SMS
  has "Tk500.00" with no space, which the Android and server pre-gates (`"tk "`) would drop before the parser.

## Payment automation Phase 1: gateways — 2026-11-26 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, default off)
- Done: migration `0272_payment_gateways.sql` (both financial realms): provider registry (13 MFS providers) with SMS
  senders (exact text + confidence official/observed/unverified + content hint for shared senders such as
  "IslamiBank" for mCash and CellFin), `briofold_gateways` (provider x type, label, display name, min/max, fixed and
  percent discount and charge, QR key, status, order, version, soft delete), optional
  `financial_receiving_accounts.gateway_id`, backfill (one "personal" gateway per shop and existing method, current
  accounts linked; deleted accounts not). Empty limit = no limit, 0 is a real value. Money arithmetic only in SQL
  (`briofold_gateway_payable`, paisa, half-up); limits compare the order amount before discount/charge (owner).
- API (`backend/internal/checkout/payment_gateways.go`): providers, list, create, edit (version check), status,
  duplicate (disabled, no accounts), delete (refused while accounts are linked), reorder, quote. Read: payments:read;
  change: signed-in payments:manage. Flag off: every route 404. Checkout, matching and AI are unchanged.
- Bug found by the tests and fixed: an unset session setting made the scope check NULL, which let the function run;
  `briofold_gateway_scope` now COALESCEs to false. The same pattern exists in older scope functions (e.g.
  `briofold_proof_scope`, 0270); not changed here, listed as an open question.
- Evidence: 0272 applied twice on PostgreSQL 16 with stand-in financial tables, `tools/testing/sql/payment-gateways-test.sql`
  (registry, backfill, arithmetic, scope isolation, validation, versions, quote reasons, duplicate/delete/reorder,
  grants) all pass locally. Go code not compiled locally (no module cache, no network): CI must prove it. CI runs the
  same SQL test (`apps/web/scripts/payment-gateways-pg-smoke.mjs`) and the new Go tests.
- Not done: QR upload (Phase 6), new providers' receiving accounts (method CHECK, Phase 7), any UI.
- Deploy note: release needs `--allow-db-change` (new functions) and the baseline files updated after release.
- Open: older scope functions with the NULL pattern; real letter case of unverified senders (learn-and-confirm, Phase 7).

## Payment automation Phase 2: numbers in a gateway — 2026-11-26 (same flag, default off)
- Done: migration `0273_gateway_accounts.sql`: per-number receive limits (daily/monthly count and amount; NULL = no
  limit, 0 = real 0), usage = incoming SMS receipts on the number per Asia/Dhaka day and month (all senders, because
  the provider's limit counts everything), `briofold_gateway_pick_account` (online, enabled, within limits, least
  recently given out = oldest payment attempt; read-only), assign a number to a gateway (method must match the
  provider), set limits, list numbers with usage. API: gateways/{id}/accounts, gateways/{id}/next-account,
  gateway-accounts/{account}/assign, gateway-accounts/{account}/limits.
- Not yet used by checkout: the customer still picks a number tile. Phase 5 switches checkout to the picked number.
- Evidence: 0272 and 0273 applied twice on PostgreSQL 16 stand-ins; `tools/testing/sql/gateway-accounts-test.sql`
  (offline skipped, rotation order, 0 vs null limits, would-cross for count and amount, outgoing ignored, all blocked,
  assign rules, cross-shop refusal, grants) passes locally; CI runs both SQL tests.
- Choice to confirm: usage counts only money that arrived (not checkouts still waiting), so two checkouts started
  at the same moment can together go over a limit by one payment.

## Payment automation Phase 3a: Pending money (review cases) — 2026-11-26 (same flag, default off)
- Done: migration `0274_payment_review_cases.sql`. The matcher already set aside SMS whose amount did not fit
  (partial/excess) or that fit two checkouts (ambiguous); they were only a reason in the incoming report. Now each
  becomes one Pending case (one per SMS, unique = the SMS is claimed), kinds underpaid/overpaid/ambiguous, with the
  suggested checkout and the candidates. Owner can approve (suggested checkout or another one = move) or reject.
  Approval is recorded as "confirmed by the shop" through briofold_payment_proofs (0271), never as an SMS-verified
  payment, so the exact-amount trigger on verified payments is untouched. A checkout can be accepted once.
- Matcher, triggers and existing functions unchanged. Cases are created only when the Pending list is read (flag on).
- API: GET payment-reviews?state=open|approved|rejected, POST payment-reviews/{id}/approve|reject.
- Evidence: `tools/testing/sql/payment-review-test.sql` (cases from the three reasons only, idempotent sync,
  underpaid -2 Tk, overpaid, conflict with two candidates and no suggestion, approve completes the checkout, second
  SMS refused for a paid checkout, decided case final, move to the owner's choice, reject, cross-shop refusal, no
  payer hash in answers) passes locally with 0272-0274 applied twice; CI runs it.
- Next: 3b tolerance (changes the matcher and the exact-amount trigger; owner approved 2026-11-26, defaults
  underpaid 0, overpaid 10 Tk), 3c TrxID without time limit.

## Payment automation: real-schema check and fix — 2026-11-26
- Applied 0272-0274 on a Neon copy of the live financial database (project "Briofold VPS copy", throwaway branch
  `test-payment-phase3`, copy made 2026-11-26 19:17). 0272 failed: `financial_receiving_accounts` is append-only
  in production, so `UPDATE ... SET gateway_id` is refused. The stand-in schema had no such rule. Fixed (PR #243):
  the link is its own table `briofold_gateway_accounts`; the stand-in now makes the financial tables append-only.
  After the fix: 8 gateways backfilled, all 14 live numbers linked; list, quote, picker, Pending list answer.
- Real data seen (counts only): 51 receipts "no exact candidate", 47 of them from payers with no checkout at all
  (money without a checkout), 2 where the payer had a checkout of the same amount on another number of the same
  shop (pg06_phone_candidate falls back to the shop's first number of that method when no exact attempt fits;
  likely wrong number chosen when a shop has several), 1 same amount outside the time window. Open question.

## Payment automation Phase 3b: tolerance — 2026-11-26 (same flag; backfilled gateways stay exact)
- Done: `0275_payment_tolerance.sql`. Gateways: underpaid tolerance (default 0) and overpaid tolerance (NULL = no
  limit, 0 = exact; new gateways via API 10 Tk, backfilled 0). Attempts copy their gateway's tolerance when written
  (trigger), so a later change never affects an open checkout. Overpaid within tolerance = normal SMS-verified
  payment (verified = what arrived, allocation = checkout amount). Underpaid within tolerance = shop-confirmed
  automatically (0271 proof + approved review case), never an SMS-verified payment. Two possible checkouts =
  ambiguous (Pending). pg06_phone_candidate attributes a phone SMS within tolerance to the checkout's number.
- pg07_match, financial_verify_payment_fields and pg06_phone_candidate are replaced only if their md5 equals the
  production version read from the copy (otherwise the migration stops). Grants kept.
- Evidence: `tools/testing/sql/production-matcher-0271.sql` recreates the three production functions in the
  stand-in database and checks their md5 equals production; `payment-tolerance-test.sql` runs the real matcher:
  exact unchanged, exact gateway 5 Tk extra -> Pending, 5 Tk extra within 10 Tk -> paid (verified 1005, allocated
  1000), 20 Tk extra -> Pending, 2 Tk short within 3 Tk -> shop-confirmed, 10 Tk short -> Pending list, snapshot
  kept after a gateway change, two candidates -> ambiguous, no limit, duplicate SMS, trigger refuses under/over,
  phone attribution. All pass locally (PG16) and on CI. 0275 also applied on the Neon copy: guard matched
  production, 41 existing attempts and 8 gateways exact, new gateway gets 10 Tk.
- Not verified: a full checkout through the production attempt issuance (plan-allowance trigger needs a full shop
  setup); the tolerance trigger runs before it and only sets two columns.

## Phone SMS number attribution fix — 2026-11-29 (owner: fix now)
- Done: `0276_phone_number_attribution.sql`. A forwarding phone does not say which SIM an SMS arrived on, and the
  phone-to-number link (pg06_devices) is empty in production. When no checkout fitted the amount exactly,
  pg06_phone_candidate used the shop's first number of that method. New order: fitting checkout (unchanged) ->
  the payer's checkouts in their window, any amount, all on one number -> the payer's latest checkout of the method
  in 24 hours -> the shop's only number of the method -> first number (unchanged fallback). Only chooses the number;
  the matcher still decides with its own rules. Replaced only if it is the 0275 version (md5).
- Evidence: `tools/testing/sql/phone-attribution-test.sql` passes with 0276 and fails without it (short payment put
  on the wrong number). On the Neon copy: applied; all 51 historic unmatched receipts get the same number as before.
- Correction: the 2 "other number" cases seen on 2026-11-26 were not wrong attribution. The payer's checkout on the
  other number was created 20 hours and 33 days before the SMS (different, older checkouts).

## Payment automation Phase 3c: TrxID without a time limit — 2026-11-29 (same flag)
- Done: `0277_trx_id_match.sql` + public proof handler. When the customer submits a TrxID on the checkout, the API
  sends HMACs of it (bKash/Nagad/Rocket, as typed and upper-case; same formula as the SMS reference in
  phone_forward.go) and the database looks for an unused incoming SMS with that TrxID on a number this checkout
  offered, same provider, any time. Kept in `briofold_proof_refs` and re-checked when the shop opens Pending and
  when the customer's checkout polls its proof status, so a later SMS is still found.
- Automatic only when the SMS sender is the number the customer gave at checkout AND the amount is within the
  attempt's tolerance: checkout confirmed (0271 path, trx_id_match), SMS claimed. Other sender (e.g. a TrxID
  copied from someone's screenshot) or amount outside tolerance: Pending case (source trx_id). A used or claimed
  SMS never pays twice. Never an SMS-verified payment.
- Evidence: `tools/testing/sql/trx-match-test.sql` (found hours later, reuse refused, other sender -> Pending, short
  -> Pending, other number not used, late SMS found on Pending read, status poll) and Go tests (HMAC equals the
  stored SMS reference formula, 6/3 refs, length limits, JSON merge). Applied on the Neon copy of live.

## Payment automation Phase 4: verification settings per gateway — 2026-11-29 (same flag)
- Done: `0278_gateway_verification.sql`. Gateway settings (Paymently Verification/Advanced/Availability tabs):
  verify_method sender (default) | trx_id; payment_window_minutes (empty = checkout expiry, never longer);
  pending_enabled (default on); auto_pending_above_minor (empty = off, needs Pending on); pause hours
  (Asia/Dhaka, may cross midnight). Saved through the existing gateway save API (every field each time).
- Copied onto each attempt when the customer picks a number (BEFORE INSERT trigger), so later edits do not
  change a running checkout. The same trigger refuses a number from a disabled or paused gateway (23514);
  quote says PAUSED.
- Matching: pg07_match edited in place (checked text replace): SMS alone only completes sender-method
  attempts; above the auto-pending amount -> Pending case `above_limit`. pg05_intent_state: checkout shows
  expired once its shortened window is over (only attempts with a window shorter than the checkout count).
  Pending off: no Pending case; a TrxID that does not fit is answered `mismatch` and the customer may try
  another TrxID.
- Not in this phase: unique amount + slots (Paymently's third method). It changes the amount the customer
  pays and the allocation cap; planned with the bank gateway (Phase 8) where it is needed most. Open question.
- Evidence: `tools/testing/sql/gateway-verification-test.sql` (defaults, 6 invalid inputs, window cut and
  expiry, window never longer, TrxID method, snapshot, auto-pending SMS and TrxID, Pending off, pause, disabled);
  all earlier suites still pass with 0278 applied twice. Applied on the Neon copy of live: all 41 old attempts
  and 9 gateways keep defaults, no attempt has a shorter window, so no existing checkout state changes.

## Payment automation Phase 5a: charge/discount lines + checkout gateway data — 2026-11-29 (same flag)
- Owner decision (2026-11-29): gateway charge/discount are separate lines; the order is paid at its own
  amount. Checkout design: new parts go into each existing checkout theme in that theme's style (5b).
- Done: `0279_checkout_gateway_lines.sql`. When the customer picks a number, the attempt stores
  base_amount_minor (order), net charge_minor or discount_minor, and amount_minor = what to send
  (e.g. 1000 + 2% = 1020). Matcher allocates received minus the charge line (1020 -> 1000 to the order, 20
  stays on the payment as the charge line); a discounted payment (950) completes the order through the
  discount line of the paid attempt (pg05_intent_state). Nothing to pay (discount >= amount) -> no number.
- `briofold_checkout_gateways(digest)` + `GET /v1/public/checkout/{token}/gateways` (flag): per offered
  number its gateway (name, type, logo, QR, verification method, pause and end time, limit reasons, lines;
  suffix only, no phone numbers) and, after the pick, that attempt's lines, window end and method.
- Evidence: `tools/testing/sql/checkout-lines-test.sql` (plain, 2% charge: 1000 not enough / 1020 pays with
  1000 allocated, 50 Tk discount: 950 pays, unpaid discount does not complete, net charge+discount, nothing
  to pay refused, paused data, grants) + Go flag test. Applied on the Neon copy of live: intent states
  unchanged (27 cancelled, 9 completed, 35 expired), no attempt got lines.
- Next: 5b checkout page UI in each theme.

## Payment automation Phase 5b: checkout page parts in every theme — 2026-11-29 (PARTIAL, same flag)
- Done: `checkout-gateway-notes.tsx` (+ module CSS, data-skin themed / gateway / classic) wired into all three
  checkout layouts (every ThemedCheckout theme, the Official gateway theme, the page without a theme);
  `GET /api/checkout/{token}/gateways` proxy; `src/lib/checkout-gateways.ts` (strict parse, lines must add up).
  - Pick step: picked number's charge/discount lines, "TrxID needed" note, closed hours ("open again from
    HH:MM") / limit / amount notices; a closed gateway cannot be paid.
  - Send step: heading and copy button use what to send (1020, not 1000), lines, Send Money / Cash Out /
    Payment instruction by number type (Official theme heading too), TrxID-only rule, countdown uses the
    shorter of checkout expiry and the number's payment window.
  - Proof panel: TrxID result (matched / Pending / mismatch / SMS not yet), never "contact support".
  - Flag off: Go 404 -> hook returns null -> page unchanged.
- Evidence: `scripts/checkout-gateways-contract.test.mjs` (parse, lines, notes, window, TrxID texts, wiring
  in every layout); `docs/evidence/payment-phase5b/sheet-360.png` and `sheet-412.png`: each theme's real CSS
  with the new markup rendered in headless Chrome (English; no Bangla font in this machine). These are a CSS
  harness (`render-harness.py`), not the live page: web deps cannot be installed here, CI does the build.
- Missing (labelled): QR image on checkout (no QR upload/serve yet; Phase 6 gateway settings page adds
  upload), theme editor preview (`checkout-preview.ts`) does not show the new parts yet, live-page
  screenshots wait for sandbox with the flag on.

## Payment automation Phase 6a: dashboard Gateways settings + Pending list — 2026-11-29 (same flag)
- Gateways (Settings → Payment methods, above the existing numbers list, only with the flag):
  list with status switch, up/down order, duplicate, delete (refused while numbers are inside), add gateway
  (provider + type), editor tabs General (names, min/max, fixed/% discount and charge), Numbers (usage
  today/this month, daily/monthly count and amount limits, move a number in from another gateway of the same
  provider), Verification (sender / TrxID, payment window), Advanced (under/overpaid tolerance, Pending
  switch, auto-pending above), Availability (pause hours, may cross midnight). Empty = no limit, 0 = 0.
- Pending (Payments → Pending tab, flag): open / accepted / rejected, reason (less, more, two checkouts,
  above auto-pending, TrxID from another sender), amounts and difference, choose the order when two fit,
  accept (shop-confirmed) or reject (frees the SMS) with a confirm step.
- Go proxy allowlist: payment-providers, gateways(+reorder/actions), gateway-accounts assign/limits,
  payment-reviews approve/reject; PATCH for gateway edits; `state` and `amount_minor` query keys.
- Evidence: CSS-harness screenshots (360/412/1280) in `docs/evidence/payment-phase6a/`; on phones the Pending
  table scrolls sideways like Receipts. `scripts/gateway-settings-contract.test.mjs` (Taka/poisha, NULL vs 0, invalid fields, wiring,
  flag gates). Typecheck/lint/build in CI.
- Next in Phase 6: unclaimed money list, SMS Data tabs (Approved/Awaiting/Used), QR upload for gateways.

## Payment automation Phase 6b: unclaimed money — 2026-11-29 (same flag)
- Done: `0280_unclaimed_money.sql` + Go `GET /unclaimed-payments`, `POST /unclaimed-payments/{sms}/attach`
  {"reference"} + Pending page view "Unclaimed money". Lists incoming SMS from the last 30 days that paid
  nothing and are not held by a Pending case (provider, number suffix, amount, time, why). The shop types the
  order reference to attach it: recorded like accepting a Pending case (shop-confirmed, decision
  `manual_attach`), never an SMS-verified payment. Paid or cancelled orders refused; expired orders allowed
  (money sent late); a reference shared by several orders is refused.
- SMS Data (Approved/Awaiting/Used): the existing SMS Data page already filters matched / unmatched /
  ambiguous / pending / invalid / duplicate / cancelled, so no new page; an SMS held by a Pending case still
  shows "unmatched" there (open question, small).
- Evidence: `tools/testing/sql/unclaimed-money-test.sql` (list window, no payer/TrxID data, errors, late
  attach, manual record, twice refused), contract test for wiring. Applied on the Neon copy of live: the
  owner's shop shows 9 unclaimed payments from the last 30 days (counts only; nothing attached).
- Still open in Phase 6: QR upload for gateways (checkout QR image).

## Payment automation Phase 6c: gateway QR code — 2026-11-29 (same flag)
- Done: `0281_gateway_qr.sql` (PNG kept in `briofold_gateway_qr` until object storage exists; qr_object_key
  names it), Go `GET/POST /gateway-qr/{id}`, `POST /gateway-qr/{id}/clear`, public `GET /checkout/{token}/qr`
  (only for the picked number's gateway while awaiting payment). The upload is decoded and written again as
  a fresh PNG (JPEG/PNG in, 32 px to 4 MP, at most 2 MB in / 512 KB stored). Dashboard: upload / replace /
  remove in the gateway editor (General tab) through a binary proxy; checkout: QR tile under the lines in
  every theme ("you can also scan it").
- Evidence: `tools/testing/sql/gateway-qr-test.sql` (non-PNG refused, set/get, not before a pick, served after,
  cleared), Go `TestCleanQRImage`, contract tests. Applied on the Neon copy of live (no QR rows).
- Phase 6 is now complete except: SMS Data does not mark SMS held by a Pending case (small, open), live
  screenshots wait for sandbox with the flag on.

## Payment automation Phase 7a: every MFS provider on the server — 2026-11-29 (same flag)
- Owner decisions 2026-11-29: turn the other wallets on when the PipraPay templates pass; compare sender
  names without case for now (exact spelling known only for a few); merge the 8 logos (#238, taken into this
  PR because #238 conflicted on PROGRESS.md).
- Done (Go, all behind BRIOFOLD_PAYMENT_GATEWAYS_ENABLED; flag off = exactly the old three):
  `mfs_providers.go` sender table (26 senders incl. Rocket 16216/01190016216/09666777777, OK Wallet 16269,
  "IslamiBank" for CellFin and mCash), phone forward list, ingest sender check, one flex rule per sender
  (CellFin/mCash told apart by their name in the text), wider amount words (Tk:, Tk., BDT, Taka), 13 wallets in
  TrxID HMACs, transaction lookup and checkout method checks; `deviceevidence.ValidMethod`.
- `0282_all_mfs_providers.sql`: method checks on accounts, attempts and receipts widened to the 13 wallets;
  the 10 functions that listed the three now read `briofold_mfs_methods()` (checked text replace;
  pg05_create_intent keeps its default three); TrxID refs up to 40.
- Evidence: Go `TestProviderFlexRulesReadPipraPayTemplates` (Upay, Tap, CellFin, OK Wallet, mCash, Pathao Pay,
  Rocket short code: exactly one rule each, right wallet and amount), outgoing/OTP rejected, flag-off
  unchanged; `all-mfs-providers-test.sql`. Applied on the Neon copy of live: no function still lists the
  three, checkout states unchanged.
- Not yet: iPay, TeleCash, TallyPay, DGEPay have no public template, so their rules are untested guesses
  (same flex rule); the web checkout and dashboard still show only bKash/Nagad/Rocket tiles (Phase 7b).

## Payment automation Phase 7b: every MFS wallet on the checkout — 2026-11-29 (same flag)
- Done: `provider-mark.tsx` lists all 13 wallets (English and Bangla names, logo/icon helpers); checkout tiles,
  Classic/Official/other themes and the success page show any of them. The original three keep their brand
  colours; the others use the existing neutral colours (no invented brand colours) and their logo file
  (TallyPay and DGEPay have no logo yet: name or initial instead). The send-money animation shows only for
  bKash/Nagad (the only ones we have). The server sends the new wallets only with the flag on.
- Evidence: contract test (13 wallets, neutral colours, animation rule) + existing checkout contract tests.
- Open: brand colours for the new wallets (owner to approve), TallyPay/DGEPay logos.
## Payment automation Phase 8a: bank gateways with receipt upload — 2026-11-29 (same flag)
- Owner decision 2026-11-29: start banks the Paymently way without bank SMS: the checkout shows the shop's
  bank account and amount, the customer pays and uploads a receipt, the shop accepts it in Receipts
  (shop-confirmed, never SMS-verified). Automatic matching from bank SMS (unique amount) waits for real samples.
- Done: `0283_bank_gateways.sql` (15 bank providers incl. "Other bank", `briofold_gateway_bank`, bank details
  in gateway JSON, `banks` in checkout data: active, open, within min/max, details filled in, only while the
  checkout is open). Go `POST /gateways/{id}/bank`. Dashboard: "Bank account" tab (bank gateways show General,
  Bank account, Availability). Checkout: "Pay by bank transfer" under the wallets in every layout, with
  account name, number (copy), branch, routing, SWIFT, lines, "send exactly" and the receipt panel.
- Evidence: `tools/testing/sql/bank-gateway-test.sql` (15 banks, not offered without details, invalid details,
  wallet gateway refused, details shown, charge line, max, paid checkout, other bank name); contract tests
  (bank tab, receipt with bank details, proxy). Applied on the Neon copy of live.
- Note: the bank account is stored as plain text (it is the shop's own public receiving account shown on
  every checkout), unlike phone numbers which are encrypted.

## Payment automation Phase 9a: UddoktaPay-compatible API — 2026-11-29 (flag BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED, off)
- Done: `POST /api/checkout-v2` (and `/api/checkout`), `/api/verify-payment` on the Go API, key in the
  `RT-UDDOKTAPAY-API-KEY` header (a normal Briofold API key). Requests are translated and handed to the existing
  merchant API (same key check, scopes, intents and money rules): create answers `{status, message,
  payment_url, invoice_id}`, verify answers UddoktaPay's fields (status COMPLETED / PENDING / ERROR, amount in
  Taka, payment_method, metadata). `transaction_id` is empty and `sender_number` only the last four digits,
  because Briofold never stores a TrxID or full number in clear. `/api/refund-payment` answers that refunds
  are made in the dashboard. Flag added to set-flag.sh.
- Evidence: Go tests (flag off 404, translation incl. Bearer key and dropped return_type, missing key 401,
  verify shape, Taka format).
- Open (owner decision needed): UddoktaPay plugins check a webhook by comparing a header to the shop's API key;
  Briofold signs webhooks with HMAC and does not keep API keys in clear, so their webhook check would fail.
  Plugins that verify on return (verify-payment) work. Also to check at deploy: the VPS proxy must pass
  `/api/*` on api.briofold.tech to the Go API.

## Payment automation Phase 12e: SSLCommerz IPN — 2026-11-30 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
- SSLCommerz sessions now send `ipn_url` (`…/sslcommerz/ipn/{token}/{gateway}`); the notice runs the same validation as the browser return (validate by val_id, else by tran_id; posted fields are not trusted) and answers 200 instead of redirecting. Closes the "customer closed the browser" gap for SSLCommerz (open item 18 still holds for bKash/Nagad/PayStation/Stripe/PayPal).
- Evidence: `sslcommerzapi` client test now requires `ipn_url` in the session form (ran locally, pass).

## Payment automation Phase 12d: checkout FAQ, report export, editor preview — 2026-11-30 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
Owner asleep 2026-11-30 01:18: "choose what you think best and keep going". Paymently's Brand settings have Themes (Briofold already has 10) and an FAQ; this adds the FAQ.
- Checkout theme settings gain an optional `faq` (up to 8; question one line ≤120, answer ≤600 with line breaks, no other keys; older settings without it stay valid). No migration: the theme body is stored as JSON and passed to the checkout as before.
- Editor: "Questions customers ask" card only when the flag is on (server prop); empty rows are dropped on save. Editor preview shows the FAQ on the pay step (text set with textContent, not HTML).
- Checkout: questions under the payment form in all three layouts, only when Go answers the gateways request (flag on) and the shop added some.
- Reports CSV export includes the Gateways rows (Taka, plus a USD row for USD gateways).
- Developer docs (webhooks): `payment.confirmed` described with an example.
- Evidence: contract test (validation edge cases, flag gating, three layouts, CSV rows), preview script still parses. No screenshots (needs a running app with the flag on).
- Open (owner decision later): per-payment `webhook_url` endpoints (created automatically at checkout creation) have the `payment.confirmed` switch off like all endpoints, so simple-API merchants get it only if they switch that endpoint on.

## Payment automation Phase 12c: store plugins (PHP SDK, WHMCS, Tutor LMS) — 2026-11-30
Owner 2026-11-30: of Paymently's 13 plugins only the popular ones now: WordPress/WooCommerce (exists), WHMCS, Tutor LMS. Owner's idea: reuse existing plugins with our name; licences checked (PipraPay WHMCS MIT, UddoktaPay Tutor LMS MIT; several others have no licence and cannot be copied).
- `integrations/php-sdk/Briofold.php`: dependency-free SDK (create BDT checkout, verify webhook signature/time/scope for payment.verified and payment.confirmed, read the payment or checkout back before marking paid, paisa without floats). `php integrations/php-sdk/sdk-test.php`: 12 checks pass against a fake API.
- `integrations/whmcs/`: WHMCS gateway module written on the SDK (the PipraPay module's shape, its API-key header check and webhook-amount trust replaced). Reference `WHMCS-<invoice>-<paisa>`; invoice paid only by the webhook after read-back, balance must equal the paid amount, `checkCbTransID` once.
- `integrations/tutor-lms/tutor-briofold/`: UddoktaPay's MIT Tutor LMS gateway rebranded (original copyright kept), using Briofold's UddoktaPay-compatible API; return carries `briofold_order` (Briofold does not append invoice_id), Briofold webhooks accepted only as a trigger for verify, invoice id as transaction id, no composer step.
- `tools/testing/php-integrations.test.mjs`: SDK copies identical, PHP tests and `php -l` on every plugin file, Tutor licence notice kept and no UddoktaPay branding left.
- Open: none run inside real WHMCS/WordPress; Tutor needs `BRIOFOLD_UDDOKTAPAY_COMPAT_ENABLED` on; other 10 platforms not built (owner: later, on demand).

## Payment automation Phase 12b: webhook for API and receipt payments — 2026-11-30 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
Owner decision 2026-11-30: new event `payment.confirmed`, sent only to endpoints that turn it on.
- Why: a checkout paid through a provider API or confirmed by the shop from a receipt sent no webhook (only SMS matches send `payment.verified`), so store plugins never heard of it.
- Done: migration `0293_confirmed_webhook.sql`: `pg07_event_types` gains `payment.confirmed` (checked against the 0017 rule first); `pg08_endpoints.confirmed_events` (default off); trigger on `briofold_payment_proofs` when a proof becomes approved → one event per checkout (unique index) with intent id, reference, Taka amount, `confirmation` = provider_api | shop_receipt, provider, `status` COMPLETED; delivered through the existing outbox (`pg08_claim` is generic) only to active opted-in endpoints; per-checkout webhook binding (0063) still applies via `payment_intent_id`. `payment.verified` unchanged.
- Go: `GET /gateway-webhooks` (endpoints, host only), `POST /gateway-webhooks/{id}/confirmed` `{"confirmed_events":bool}`. Web: switch per endpoint on the Gateways page.
- Evidence: `tools/testing/sql/confirmed-webhook-test.sql` (off by default, host only — no URL secrets, opted-in active endpoint only, once per checkout, API and receipt payloads, other realm), suite 0272–0293 twice, contract test. Test stub `pg07_events`/`pg08_endpoints` now mirror production (nullable payment_id, 0017 type rule, url). Applied on the Neon test branch (constraint matched the 0017 rule there).
- WooCommerce plugin: handles `payment.confirmed` (`verifyBriofoldConfirmed`, then reads the checkout and requires state completed + same reference/amount/BDT; checkout id as transaction id). `php integrations/woocommerce/verify-test.php`: 8 checks pass (tampering, stale, other realm, USD, unknown confirmation, old verifier refuses the new type).
- Open: not run inside a real WordPress; webhook docs page not updated; other platforms' plugins not built yet.

## Payment automation Phase 12a: report by gateway — 2026-11-30 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
- Why: the existing report (`pg13_reports`) counts only payments matched from SMS. API payments and receipt-confirmed checkouts (bank, USD/crypto by hand) were in no report.
- Done: migration `0292_gateway_report.sql` (read only): `briofold_gateway_report` — SMS payments by the gateway their number belongs to (+ charge/discount), SMS payments on numbers with no gateway, completed API payments by gateway (Taka, and USD total for USD gateways), receipt-confirmed checkouts as one line (a receipt does not say which gateway). Scope-checked, range ≤366 days.
- Go: `GET /reports` adds `gateways` when the flag is on and no account filter is set. Web: Reports gets a "Gateways" tab only when that data is present (way: SMS match / Provider API / Receipt, payments, amount, USD beside it, total).
- Evidence: `tools/testing/sql/gateway-report-test.sql` (each API payment and each SMS payment counted once, receipts not double counted with API, Stripe Taka+USD, refusals, other realm), suite 0272–0292 twice, `gateway-report` unit test; run on the Neon test branch against the real schema (empty totals there). Test stub `financial_payments` gained `verified_at` like production.
- Open: summary cards still show SMS-verified totals only (labelled as verified); receipt-confirmed checkouts are not attributed to a gateway; CSV export does not include the Gateways tab yet.

## Payment automation Phase 11g: Cryptomus — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
Owner 2026-11-29: Cryptomus, then Phase 12; Paddle left out until a shop needs it (it is for software/subscriptions).
- Done: migration `0291_cryptomus_api.sql` (provider `cryptomus_api`, USD at the shop's rate, 0290 rule). Go `backend/internal/cryptomusapi` (invoice create and info, sign = md5(base64(body)+key) as published at doc.cryptomus.com), `checkout/cryptomus.go`: our order id is recorded before the invoice; the return and Cryptomus's server callback only trigger a read of the invoice (bodies not trusted); paid/paid_over + exact USD invoice amount → paid; wrong_amount/fail/cancel → failed; waiting statuses leave the checkout open until the callback.
- Web: Merchant UUID / Payment API key fields, USD rate, start route follows `*.cryptomus.com`.
- Evidence: client test against a fake Cryptomus incl. the published empty-body signature (ran locally, pass), SQL (500 Tk at 120 = 4.17 USD, paid), suite 0272–0291 twice, Go handler test, contract tests. Applied on the Neon test branch.
- Open: Cryptomus has no sandbox host (test with a small live invoice). The callback is the first webhook-style listener; the other API gateways still have none.

## Payment automation Phase 11f: Stripe and PayPal in USD at the shop's rate — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
- Done: migration `0290_stripe_paypal.sql`: providers `stripe_api`, `paypal_api`; `briofold_gateway_api_rate` (shop's rate); `briofold_api_payments` gains `currency` and `provider_amount`; checkout offers a USD API gateway only with a rate and shows the USD amount (rounded up); `briofold_api_payment_finish(…, currency, …)` confirms only for Completed + the same currency + the exact amount; the old Taka form answers in BDT, so bKash/Nagad/SSLCommerz/PayStation behave as before (their tests still pass after 0290).
- Go: `backend/internal/stripeapi` (Checkout Session create with idempotency key, read back), `backend/internal/paypalapi` (OAuth token, Orders v2 create, capture, read back when already captured), `checkout/stripe_paypal.go` (start; `GET …/stripe/return/{token}/{gateway}?session_id=` reads the session; `GET …/paypal/return/{token}/{gateway}?token=` captures). Dashboard: rate can be saved on its own (`{"rate_minor":…}`) or with credentials.
- Web: Stripe secret key / PayPal client id + secret (write-only), "Rate: Tk for 1 USD", checkout shows "You pay 8.17 USD (the shop's rate)", start route follows checkout.stripe.com and *.paypal.com.
- Evidence: client tests against fake Stripe and PayPal (ran locally, pass), `tools/testing/sql/stripe-paypal-test.sql` (no rate → hidden; Taka answer, wrong currency, one cent less → refused; exact USD → paid; Taka and USD both recorded), suite 0272–0290 twice, Go handler tests, contract tests. Applied on the Neon test branch.
- Open: Stripe and PayPal do not open business accounts for Bangladesh companies (as far as known; the shop needs an account abroad). No webhook listeners yet (a lost browser return is not recovered). Cryptomus and Paddle not built.

## Payment automation Phase 11e: USD / crypto gateways paid by hand — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
Owner decision 2026-11-29: the shop sets its own rate on each gateway (no outside rate service). Upay/DgePay/EBL API wait for the providers' documents.
- Done: migration `0289_foreign_gateways.sql`: 8 providers (kind `other`): Binance Pay, Bybit Pay, PayPal (Personal), USDT, USDC, Bitcoin, Ethereum, Vodafone Cash (EGP). `briofold_gateway_foreign` holds the rate (paisa per 1 unit), the Pay ID / wallet address / PayPal email, network and a note. The foreign amount is computed in the database with numeric, always rounded up (1000 Tk at 122.50 = 8.17 USD; at 1.2 crore Tk/BTC = 0.00008334 BTC). Checkout data gains `foreign`. Nothing decides money automatically: the customer uploads the receipt and the shop confirms it in Receipts (0271 path), and the order is paid at its Taka amount.
- Go: dashboard `POST /gateways/{id}/foreign`. Web: "Rate and account" tab, checkout "Pay in USD or crypto" section in all three layouts with copyable address and exact amount (integer formatting, no floating point) and the receipt panel.
- Evidence: `tools/testing/sql/foreign-gateway-test.sql` (rounding, refusals, checkout amount), suite 0272–0289 twice, contract tests (receipt panel counts updated 8→11 and themed 3→4 / gateway 2→3, because each layout gains one more panel), `foreignText` unit checks. Applied on the Neon test branch.
- Open: API-based Stripe, PayPal (merchant), Cryptomus, Paddle are not built yet; there is no on-chain check of crypto payments (the shop checks its wallet). Logos for these providers.

## Payment automation Phase 11d: PayStation — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
- Done: migration `0288_paystation_api.sql` (provider `paystation_api`, same 0285 money rule). Go `backend/internal/paystationapi` (initiate-payment, transaction-status by invoice, as published at paystation.com.bd/documentation, read 2026-11-29), `checkout/paystation.go`: start records our invoice before opening PayStation's page; the callback carries the invoice in its path, so PayStation's own parameters are not needed or trusted; status success + exact amount → paid, failed → failed, processing/refund → untouched. The shop pays PayStation's charge (`pay_with_charge` 0).
- Web: Merchant ID / Password fields (write-only), start route follows `*.paystation.com.bd`.
- Evidence: `paystationapi/client_test.go` against a fake PayStation (ran locally, pass), SQL suite 0272–0288 twice, Go handler test (flag off), contract test. Applied on the Neon test branch.
- Open: callback method (GET or POST) not stated by PayStation, both are routed. Placeholder customer fields as with SSLCommerz. Needs PayStation sandbox merchant.
- Not started: Upay API, DgePay API, Eastern Bank API — their merchant API documents are not public (searched); need the documents from the providers.

## Payment automation Phase 11c: SSLCommerz — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
- Done: migration `0287_sslcommerz_api.sql` (provider `sslcommerz_api`, same 0285 money rule). Go `backend/internal/sslcommerzapi` (session, validate by val_id, find by tran_id), `checkout/sslcommerz.go`: start records the attempt before opening the hosted page; `POST /v1/public/api-gateways/sslcommerz/{success|fail|cancel}/{token}/{gatewayID}` validates with SSLCommerz (posted fields not trusted) and returns the customer with 303. Paid = VALID/VALIDATED, BDT, exact amount. Risk-flagged (risk_level 1) payments leave the checkout open for the shop to decide in SSLCommerz. Declined attempts are marked failed; the customer can try again.
- Web: Store ID / Store password fields (write-only), checkout note that SSLCommerz takes cards, banks and wallets, start route follows `*.sslcommerz.com`.
- Evidence: `sslcommerzapi/client_test.go` against a fake SSLCommerz (run locally, pass), SQL suite 0272–0287 twice (decline then pay), Go handler test (flag off), contract test. Applied on the Neon test branch.
- Open: SSLCommerz requires customer name/email/phone fields; Briofold sends neutral placeholders (no personal data) — confirm SSLCommerz accepts this for live stores. No IPN listener yet (a lost browser return is not recovered until IPN or a check is added). Needs SSLCommerz sandbox store (free sign-up at developer.sslcommerz.com — guess, not checked).

## Payment automation Phase 11b: Nagad API — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
Owner 2026-11-29 20:54: order agreed — Nagad API, then SSLCommerz, then Upay/DgePay/PayStation, crypto/USD last (after the rate decision); then Phase 12.
- Done: migration `0286_nagad_api.sql` (provider `nagad_api`; `briofold_gateway_api_provider` scoped lookup so the API checks the right credentials before sealing). Same money rule as 0285: confirmed only for Nagad verify status Success (stored as Completed) and the exact amount, once.
- Go: `backend/internal/nagadapi` (initialize + complete with RSA-encrypted, merchant-signed sensitiveData; Nagad's answers decrypted and signature-checked; verify), `checkout/api_gateways.go` generalized per provider, `GET /v1/public/api-gateways/nagad/callback/{token}/{gatewayID}` (always re-verifies with Nagad; query string not trusted), X-KM-IP-V4 from the customer address.
- Web: API credentials tab shows fields per provider (Nagad: merchant ID, number, private key, Nagad public key); checkout button names the provider; start route follows only bKash/Nagad pages.
- Evidence: `nagadapi/client_test.go` against a fake Nagad (encryption, merchant signature, Nagad signature, forged answer refused) — ran locally, pass; SQL suite 0272–0286 twice, pass; contract test. Applied on the Neon test branch.
- Open: Nagad base URLs and API version from Nagad's published guide (guess until the sandbox confirms); needs Nagad merchant sandbox credentials. Sandbox payment page is plain http (allowed only for sandbox.mynagad.com).

## Payment automation Phase 11a: bKash API Checkout — 2026-11-29 (flag BRIOFOLD_PAYMENT_GATEWAYS_ENABLED, off)
Owner decision 2026-11-29: Phase 11 starts with bKash API Checkout (Tokenized).
- Done: migration `0285_api_gateways.sql` (provider `bkash_api`, kind `api`; `briofold_gateway_api` holds AES-GCM sealed merchant credentials, bound to workspace|realm|gateway, key only on the API server; `briofold_api_payments` one row per bKash paymentID; `briofold_api_payment_finish` confirms the checkout (proof `approved`, reason `api_bkash_api`) only for status Completed AND the exact payable amount, once; less money, failed, or paid twice never touch the checkout; checkout data gains `apis`, gateway JSON gains `api` = configured/sandbox only, never the secrets).
- Go: `backend/internal/bkashapi` (token grant, create, execute, query), `deviceevidence.Decrypt`, `checkout/api_gateways.go`: dashboard `POST /gateways/{id}/api`, public `POST /v1/public/checkout/{token}/api/{gatewayID}` → bKash page, `GET /v1/public/api-gateways/bkash/callback` → execute (query on lost answer) → back to the checkout page. Env `BRIOFOLD_PUBLIC_API_URL`/`BRIOFOLD_PUBLIC_WEB_URL` (https only, defaults api.briofold.tech / briofold.tech).
- Web: dashboard "API credentials" tab (write-only, masked), checkout "Pay directly with bKash" in all three layouts, Next route only follows `*.bka.sh` https pages.
- Evidence: `tools/testing/sql/api-gateway-test.sql` (whole suite 0272–0285 applied twice, all pass), Go tests `bkashapi/client_test.go` (fake bKash server), `checkout/api_gateways_test.go` (sealing bound per gateway/realm, flag off = 404), contract test in `gateway-settings-contract.test.mjs`. Applied on Neon test branch `br-muddy-rain-aodo1nhv`.
- Not done / open: no real bKash call yet — needs the shop's bKash sandbox credentials (username, password, app key, app secret) and the VPS to reach bka.sh; no screenshots (flag off, needs a running API). Refund via API not built. VPS proxy must pass `/v1/public/api-gateways/*`.

## Payment automation Phase 10a: balance chain against fake SMS — 2026-11-29 (flag BRIOFOLD_BALANCE_CHAIN_ENABLED, off)
- Owner 2026-11-29: every wallet SMS (received, cash out, payment) shows the balance, so track the chain.
- Done: `deviceevidence.ReadBalance`; the phone path stores each receipt's balance (with its amount) and, for
  wallet SMS that are not a payment received (cash out, payment, send money), only balance and time (the text
  is not stored), per phone, SIM and wallet (`0284_balance_chain.sql`, `briofold_balance_points`).
  `briofold_balance_check`: consistent when balance = previous balance + amount. Gateway setting
  balance_check off (default) / warn / pending, copied onto attempts; with pending, a receipt that is not
  consistent never completes automatically (SMS, TrxID and underpaid paths) and goes to Pending
  ('balance_check'). Pending page view "Balance warnings" (last 30 days). Flag added to set-flag.sh.
- Evidence: Go `TestReadBalance`; `tools/testing/sql/balance-chain-test.sql` (default off, saved, real receipt
  consistent and paid, fake breaks the chain, not paid, in Pending and in warnings, others unchanged, revoked
  phone ignored); contract test. Applied on the Neon copy of live (no attempt changed).
- Needs the Android app to forward the other wallet SMS (cash out, payment): it forwards only payment
  received today, so until an app release the chain has gaps and "pending" would send too many to Pending.
  Use "warn" until then (owner decision when enabling).
