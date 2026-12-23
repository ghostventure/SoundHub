# SoundHub native macOS plan

## Goal

Build a native SwiftUI macOS client for SoundHub's open-source music workflows while keeping the existing React/Node service as the initial behavior reference. The native client must use a documented, authenticated API; it must not connect directly to MariaDB or contain AWS credentials.

## Initial repository findings

- The checked-out repository is `SoundHub/SoundHub`, branch `dev`, at `3cd08de`.
- The existing client is React 0.13/Flux and the service is Node 0.12-era Express, Sequelize 3, MariaDB, and an S3 upload route.
- The core product model is a song-node tree: users listen, vote, favorite, branch an existing song, and follow its contribution tree.
- Express endpoints include `/login`, `/signup`, `/getuser`, `/allSongs`, `/allSongSort`, `/tree`, `/mySongs`, `/myForks`, `/myFavs`, `/addFork`, `/addFav`, `/myVotes`, `/addVote`, `/addSong`, profile updates, and `/s3` upload handling.
- Backend hosting, database availability, and the state of the historical AWS bucket are not verified. No production services were contacted.

## Phased implementation

1. **Native foundation:** create an isolated SwiftUI macOS app target under `macos/SoundHub`, using clearly labeled local preview data while the interface is built out.
2. **Workflow parity:** implemented the native Discover, Song Tree, MyHub, profile, creation, import, and player screens. Remaining interaction gaps are tracked below.
3. **SoundCloud import:** the Mac app connects to a personal SoundCloud account through OAuth authorization code + PKCE and lists the user's `/me/tracks` library. Client ID, Client Secret, and user tokens are stored in macOS Keychain. The separate public-link resolver uses server-side client credentials.
4. **SoundHub data:** an authenticated v2 API now covers catalog/tree reads, auth/session handling, MyHub reads, and song/member writes. No production service origin or deployment has been verified.
5. **Member actions and uploads:** favorite, vote, branch, profile URL, and password actions are implemented through v2. Native audio and image pickers use the authenticated S3-compatible signing endpoint. Never reuse the legacy public S3 signer for native uploads.
6. **Packaging:** maintain the app icon and one-instance behavior, then complete offline/cache policy, a local Debug build, and separate Developer ID signing/notarization work.

## Backend blockers found in source

- The v2 API uses session-derived identity, but legacy routes still trust caller-supplied numeric `userId` values and `/addSong` accepts client-supplied author fields. Native writes must use v2; legacy routes need separate hardening before they can be trusted.
- The browser stores a readable ID/username/avatar cookie and uses the ID as login state; the server does not validate it. Unknown-user login can dereference a missing result.
- The original `app/db.js` contained a literal MariaDB username/password. It now requires `DATABASE_URL` in production and uses local SQLite for development; rotate any old credential that was ever used outside local development.
- Raw SQL interpolates caller-supplied IDs in favorites/forks/votes queries, and song sorting interpolates caller-supplied sort order. Parameterize IDs and use a strict sort-key allowlist.
- `/login` returns a user model as `response.user`; `/signup` returns a user model as `userData`. Both may serialize the password hash. Return a narrow public user DTO and never return password hashes.
- `/getuser` loads by a caller-supplied ID. Define public/private fields and enforce authenticated ownership for private profile data.
- The `/s3` route uses a hard-coded bucket and public-read ACL. Review upload authorization, file type/size, object naming, malware/abuse controls, and whether audio is intentionally public before reuse.
- Dependency versions are very old. Upgrade and security review the service before exposing it to a new native client or deploying changes.

## Decisions needed before connecting the app to a live service

- Confirm the authoritative API base URL and whether it is currently operated.
- Confirm whether the server may be updated to issue bearer sessions and enforce user identity for writes.
- Confirm public audio visibility, user/profile field visibility, upload policy, and attribution/licensing rules for branches.
- Supported minimum is macOS 13; the app is distributed as a public release. Signing and notarization remain separate release considerations.

## Guardrails

- No production database or S3 access until an owner-provided environment and authorization path are confirmed.
- Do not embed MariaDB or AWS credentials in the Swift app.
- Keep the first native milestone read-only until API authentication is corrected.
- Preserve the `dev` branch and existing web source; put the native implementation under `macos/SoundHub`.

## Initial implementation assignments

- Native SwiftUI foundation: add the isolated app shell and document API integration seams.
- Product workflow map: prioritize anonymous discovery/listening and tree exploration before member-only writes.
- Backend review: document authorization, SQL, response-shape, and upload blockers before enabling login, favorites, votes, branches, or uploads.

## Current implementation status

- As of 2026-12-23, SoundHub for Mac 1.0.2 (build 3) is distributed as a production release. Earlier rollout notes in this document describe its initial release as a preview; the app remains ad-hoc signed and not Apple-notarized.

- The native SwiftUI target exists at `macos/SoundHub`. On 2026-12-21, `xcodebuild` completed a Debug build for the current macOS source using the installed Xcode, and the rebuilt app launched from `~/Applications/SoundHub.app`. This verifies compilation and launch, not a full end-to-end session against configured SoundHub and SoundCloud services.
- The app includes Discover, hierarchical Song Tree, MyHub collections, account sign-in, profile editing, song and branch creation, SoundCloud metadata import, About, and a persistent player.
- This port is based on the legacy React/Node client in this repository; no separate Windows-client source is present in the checkout. Native Discover defaults to the legacy Hottest feed and also offers Newest plus additional catalog sorts. The app persists local sample songs, branches, favorites, votes, profile edits, and copied audio in Application Support. It uses the authenticated v2 API for account, MyHub, song, branch, favorite, vote, paged catalog, tree, and media upload workflows. The Express service now has database-backed cookie sessions and session-derived member writes. Production still requires configured secrets and a shared `DATABASE_URL`; media storage and SoundCloud playback also require their service credentials/configuration.
- The app now uses the existing SoundHub wave mark in its window and Dock icon, and enforces one process per macOS user with bundle-ID detection and an Application Support file lock.
- Native SoundCloud playback uses authenticated AAC HLS stream links, resolves SoundCloud API redirects with bounded `HEAD` requests, keeps OAuth credentials on the API host, and passes a validated CDN URL to AVPlayer. In-app playback was confirmed by the user after the redirect fix; the resolver was then strengthened to handle multiple redirects and surface expired sessions correctly.
- The current UI has File and SoundHub application menus, persistent compact library rows, lazy SoundCloud track rows, recoverable empty filter states, multi-select queueing, playlist play/queue actions, and drag reordering in the playback queue.
- Historical rollout: Version 1.0.1 (build 2), a universal Intel and Apple silicon ad-hoc-signed app initially described as a preview, was deployed to the original Firebase Hosting site on 2026-11-16. The Mac download was verified against the staged ZIP checksum; the existing Windows download and guide endpoints remained available. Version 1.0.2 is now the production release.
- Earlier work reported a universal build, launch, and one-instance check. Those checks do not cover the current combined changes. No API request, production service, or test suite has been exercised in this audit.

## Remaining parity and rollout gaps

- The checked-in legacy React client is the only comparison source available; a separate Windows client could not be audited from this repository.
- Remote audio and profile-image uploads are wired through the signed v2 upload flow, but require configured S3-compatible storage. SoundCloud account authorization and uploads library access require the redirect URI `http://127.0.0.1:49832/callback`. The public-link resolver requires server-side SoundCloud client credentials.
- Native sharing uses the configured HTTPS `/tree/<root>&<song>` route when connected, matching the legacy client; local preview mode uses `soundhub://tree/<root>&<song>`. Opening HTTPS links directly in the app still requires an Associated Domains entitlement and a matching `apple-app-site-association` file on the service domain.
- A full Xcode build and end-to-end run against a configured service remain unverified for the current combined changes. Production still requires secrets, a shared database, media storage configuration, and a verified deployment. Legacy ID-based mutation and S3 routes remain security risks if exposed.
