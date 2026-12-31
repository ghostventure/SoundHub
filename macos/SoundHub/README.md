# SoundHub for macOS

SoundHub by Black Lion Studios: [soundhub-blsdesktop.web.app](https://soundhub-blsdesktop.web.app)

Native SwiftUI SoundCloud account client for macOS, with SoundHub catalog workflows retained where a SoundHub backend is available. The app opens on Home, with the SoundCloud library and connection status surfaced there and in the sidebar. First launch presents a branded SoundCloud setup sheet; SoundCloud credentials are managed in Profile. User-created local content persists under `~/Library/Application Support/SoundHub`.

The current public Mac release is version 1.1.0 (Build 1), requires macOS 13 or later, and supports Intel and Apple silicon. It includes public SoundCloud track discovery, optional upload cover art, and a startup GitHub stable-release update check. The release is ad-hoc signed and not notarized by Apple.

The current interface includes Home with paginated search/sorting and track actions, a hierarchical Song Tree, MyHub collections, profile editing, song/branch creation, and a direct SoundCloud account library with uploads, likes, recent history, personal playlists, uploads/metadata management, direct playback, and a queue. SoundHub member actions require a configured backend and an authenticated account. The app uses an HttpOnly session cookie. First launch requires a versioned terms/privacy acknowledgment and creates a local PDF receipt; see [`docs/SOUNDHUB_MACOS_LEGAL_TERMS.md`](../../docs/SOUNDHUB_MACOS_LEGAL_TERMS.md) for the draft terms, privacy summary, official references, and publisher launch checklist.

The SoundCloud library supports public-track discovery in Explore, paged search results, compact rows, lazy loading of visible track rows, search/filter recovery, multi-select queueing, and playing or queueing a whole playlist. Queue items can be reordered by dragging when shuffle is off. SoundCloud uploads support optional JPG/PNG cover art up to 2 MB, while large audio assets are streamed from disk. File-menu actions cover song and playlist creation, SoundCloud uploads, audio downloads for the selected song, and library refresh. The SoundHub app menu opens Profile, MyHub, and SoundCloud and provides account connection actions.

Public SoundCloud tracks can be imported into the SoundHub catalog as new songs. The Create screen carries over the artist, genre, description, and SoundCloud permalink, and checks the title against the current SoundHub title rules. Private track links are not imported.

SoundCloud account workflows connect directly to SoundCloud using each person's Client ID and Client Secret. The callback URL is `http://127.0.0.1:49832/callback`; OAuth uses PKCE. The Client Secret is stored in macOS Keychain. After first sign-in, users choose whether OAuth tokens are saved in Keychain for auto-login or kept in memory only for that app run. The SoundCloud library does not require a SoundHub server URL. SoundHub catalog/member workflows are separate and require the optional independently hosted SoundHub backend. The service uses database-backed sessions and rate limits; production also requires `SESSION_SECRET`, a shared `DATABASE_URL`, and configured media storage credentials.

SoundCloud track playback uses the native AVPlayer. The resolver handles authenticated SoundCloud stream redirects and validates the final CDN URL before playback; browser launches are for OAuth and user-selected external links, not audio playback.

This port is based on the legacy React/Node source in this repository; no separate Windows client source was available for comparison. Discover opens on Hottest, matching the legacy default, and also offers Newest and additional catalog sorts.

The existing SoundHub wave mark is used in the window and macOS Dock. Open `SoundHub.xcodeproj` and build the `SoundHub` scheme for macOS 13 or later. The app enforces a single running instance per macOS user.

Key shortcuts include ⌘K for searchable Quick Actions, ⌘1–⌘6 for navigation, ⌘F to focus search, ⇧⌘P for play/pause, ⌥⌘←/→ for previous/next, ⌥⌘N for a new song, ⇧⌘N for a new playlist, ⌘U for upload, ⇧⌘E to download the selected song's audio, ⇧⌘R to refresh SoundCloud uploads, and ⌘, to open Profile.

See [the SoundCloud user guide](../../docs/SOUNDCLOUD_USER_GUIDE.md) for setup and app workflows, and the [macOS release process](../../docs/MACOS-RELEASE-PROCESS.md) for build and publishing steps.
