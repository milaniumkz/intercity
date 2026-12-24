# Permanent InterCity customer/driver sessions

## Behavior

- Passenger and driver refresh credentials have no calendar expiry. Each authenticated device has its own revocable database session family; access JWTs remain valid for at most 24 hours and are checked against the active session family. Admin refresh policy stays 90 days.
- Login, registration, and password recovery produce the same session policy. The normal `/auth/refresh` endpoint rotates the credential; a client resumes an expired access token after returning online without submitting a password again.
- An independent 256-bit retry token is persisted before sending a refresh. If the server commits and the response is lost, the original retry token recovers the same active successor (including after process death or a prolonged outage). Without the correct proof, the consumed token is rejected. Legacy clients retain their old 30-second concurrent retry window.
- A refresh credential is never accepted as an access JWT. Password change/reset, administrative revocation, blocking, and account deletion remain security exceptions to persistent sign-in.
- The mobile client commits access, refresh, and in-progress retry state as one secure-storage value. Timeout, cancellation, storage, malformed response, 403 proxy errors, 429, and 5xx do not prove logout. A definitive refresh 401 does. Multiple API clients in the same process share the refresh coordinator.
- Manual sign-out first removes local credentials, then requests server-side revocation of that device only where connectivity permits. Offline sign-out is local immediately; it cannot contact the server. It never stores old credentials merely to retry the logout.
- Android secure-storage preferences are excluded from backup/device transfer. Both platforms have a separate non-backed-up app-container installation marker (Android no-backup files and iOS Application Support). Deleted and reinstalled apps cannot use a session created under the previous marker, even if Keychain or backup credentials survive.

## Rollout and boundaries

Deploy server/migration before shipping the updated mobile client. Existing *valid* legacy sessions automatically migrate at their next refresh (no password). Expired/unrevoked but already-invalid legacy tokens are not revived; if already expired or removed, a new login is required once. The first upgrade cannot identify an old reinstall that predated the install marker, so legacy credentials are preserved for that upgrade; subsequent real reinstalls are detected. Old app versions cannot use long-lived lost-response retry proof until the update. OS offloading without deleting app data is not an uninstall.

Do not delete old credential rows manually; server rotation removes consumed ancestors after their compatibility grace, and security revocation deletes the device/account sessions. Protect the database, signing keys, and device secure storage as critical secrets. No user has an unlimited access JWT. True permanent refresh credentials must be revocable; compromise, blocked accounts, and password recovery cannot keep the old session alive.

## Verification

The existing `auth_sessions_verify.yml` pull-request workflow uses an isolated PostgreSQL service, never production. The regression tests exercise next-day access expiry, 20 rotations and devices, ordinary non-expiring versus finite administrator credentials, ambiguous commit after prolonged offline, incorrect proof, device-specific logout, legacy token promotion, database ownership/expiry, and security revocation. Flutter tests cover timeout, proxy/5xx, broken response, process-restart nonce reuse, mobile reinstall marker logic, logout racing a refresh, and the existing startup, network, multipart and session scenarios. Native compile checks must succeed; simulated marker tests do not replace an actual install/uninstall test on iPhone and Android.

A separate hosted `native_session_lifecycle.yml` test exercises the real app container and secure storage using only synthetic credentials: seed, force-stop/relaunch, clear Android app data, uninstall/reinstall on both platforms. The job uses an Android emulator and an iOS simulator without production credentials or network API calls. Native device/OS coverage beyond those runners remains a separate release check.
