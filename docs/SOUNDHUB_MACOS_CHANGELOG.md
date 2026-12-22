# SoundHub for macOS — Change Notes

## Unreleased · 2026-12-22

- Added Explore search for public SoundCloud tracks with debounced queries and paged results.
- Added optional JPG/PNG cover art to SoundCloud uploads while keeping large audio assets streamed from disk.

- Added File menu actions for creating SoundHub songs and SoundCloud playlists, uploading SoundCloud tracks, downloading selected song audio, and refreshing uploads.
- Added SoundHub app-menu actions for Settings/Profile, MyHub, SoundCloud library, connect, and sign out.
- Added keyboard shortcuts for search, playback, navigation, song/playlist creation, uploads, downloads, and library refresh.
- Added whole-playlist playback and queueing, plus multi-select queueing in selection order with per-track resolution progress and error feedback.
- Added drag reordering for upcoming queue items while shuffle is off.
- Added a persistent compact-row option, lazy SoundCloud track rows, visible/total track counts, and a reset action when filters produce no matches.
- Cached catalog search suggestion values to avoid rebuilding the suggestion source for every keystroke.
- Added **Create SoundHub song** for public SoundCloud tracks, carrying over metadata and the source permalink while excluding private links.

### Verification

- `xcodebuild -project macos/SoundHub/SoundHub.xcodeproj -scheme SoundHub -configuration Debug -derivedDataPath /tmp/SoundHubDerivedData build` succeeded.
- The rebuilt app was installed in `~/Applications/SoundHub.app` and launched.
- Live SoundCloud search and upload behavior was not exercised against a connected account.
