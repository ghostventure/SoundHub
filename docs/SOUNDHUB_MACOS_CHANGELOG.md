# SoundHub for macOS — Change Notes

## 1.1.0 (Build 1) · 2026-12-30 · published

- Added a quiet GitHub stable-release check at app startup, limited to once per day.
- When a newer stable version is available, SoundHub presents **Accept** and **Decline**. Declining suppresses that version; accepting opens the official Firebase installer download, whose manager verifies the GitHub release before offering installation.
- Set the app version to 1.1.0, build 1. Published as the universal macOS release `v1.1.0`.

## 1.0.3 · 2026-12-28

- Added a versioned first-run Terms and Privacy acknowledgment, an age/guardian self-confirmation, and a local consent PDF saved automatically to `~/Documents/SoundHub Legal Notices.pdf`.
- Added profile contact email, artist bio, location, and HTTPS website fields, with local persistence and authenticated SoundHub account sync.
- Added a VS Code workspace with build, run, and backend syntax-check tasks; Xcode remains required for macOS app builds.
- Hardened service URL validation, authenticated redirects, readiness checks, optimistic action rollback, and streamed upload handling; bounded JSON request bodies on the Express backend.
- Added `docs/SOUNDHUB_MACOS_LEGAL_TERMS.md` with Terms, DMCA guidance, privacy disclosures, malware/security policy, and a publisher compliance checklist.
- Added a separate universal macOS bootstrap manager that fetches the latest stable DMG, verifies GitHub's asset digest and size, asks for installation approval, then uses the macOS administrator dialog to update `/Applications/SoundHub.app`.
- The bootstrap manager opens SoundHub only after the user approves installation. It does not bundle the SoundHub app, clear Gatekeeper quarantine, or notarize the release.
- Distribution follows the manager-only website flow: Firebase hosts `SoundHub-Installation-Manager-macOS-1.0.3.zip`; the manager fetches `SoundHub-macOS-1.0.3-build4.dmg` from the [GitHub v1.0.3 release](https://github.com/ghostventure/SoundHub/releases/tag/v1.0.3). Musicians start at the Firebase site and do not need to visit GitHub.
- The universal app DMG is ad-hoc signed and not notarized by Apple. The manager ZIP contains only the manager app, not `SoundHub.app` or the DMG.

## 1.0.2 · 2026-12-22

- Added Explore search for public SoundCloud tracks with debounced queries and paged results.
- Added optional JPG/PNG cover art to SoundCloud uploads while keeping large audio assets streamed from disk.

The 1.1.0 (Build 1) production release is ad-hoc signed and has not been notarized by Apple. It requires macOS 13 or later and supports Intel and Apple silicon.

- Added File menu actions for creating SoundHub songs and SoundCloud playlists, uploading SoundCloud tracks, downloading selected song audio, and refreshing uploads.
- Added SoundHub app-menu actions for Settings/Profile, MyHub, SoundCloud library, connect, and sign out.
- Added keyboard shortcuts for search, playback, navigation, song/playlist creation, uploads, downloads, and library refresh.
- Added whole-playlist playback and queueing, plus multi-select queueing in selection order with per-track resolution progress and error feedback.
- Added drag reordering for upcoming queue items while shuffle is off.
- Added a persistent compact-row option, lazy SoundCloud track rows, visible/total track counts, and a reset action when filters produce no matches.
- Cached catalog search suggestion values to avoid rebuilding the suggestion source for every keystroke.
- Added **Create SoundHub song** for public SoundCloud tracks, carrying over metadata and the source permalink while excluding private links.

### Verification

- `xcodebuild -project macos/SoundHub/SoundHub.xcodeproj -scheme SoundHub -configuration Release -derivedDataPath /tmp/SoundHubUniversal -arch x86_64 -arch arm64 ONLY_ACTIVE_ARCH=NO build` succeeded; the binary contains both architectures.
- The rebuilt app was installed in `~/Applications/SoundHub.app` and launched.
- Live SoundCloud search and upload behavior was not exercised against a connected account.
