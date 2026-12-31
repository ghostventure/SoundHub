# SoundHub website and macOS release notes

## Latest update · 2026-12-30 · Mac 1.1.0 (Build 1) release

For the repeatable build and publish sequence, see [the macOS release process](MACOS-RELEASE-PROCESS.md).

- The live website is <https://soundhub-by-black-lion-studios.web.app/>. Its Windows and Mac download buttons serve small manager files from Firebase; neither button serves a SoundHub app payload.
- Windows manager: <https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-Windows-1.1.0.exe>. It fetches the separate Windows package from the [GitHub v1.1.0 release](https://github.com/ghostventure/soundcloud-desktop/releases/tag/v1.1.0).
- Mac manager: <https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-macOS-1.1.0.zip>. This manager checks GitHub’s latest stable release and fetches/verifies the universal `SoundHub-macOS-1.1.0-build1.dmg` from [GitHub v1.1.0](https://github.com/ghostventure/SoundHub/releases/tag/v1.1.0), then offers **Install** or **Later**.
- Firebase serves each manager's `.sha256` sidecar. The manager releases and app payloads stay on GitHub; musicians do not have to browse GitHub.
- Current Mac app release: **1.1.0 (Build 1)**. It is ad-hoc signed and not notarized by Apple. The manager ZIP contains only `SoundHub Installer.app`; it does not bundle `SoundHub.app` or the DMG.
- The source of truth for the live website is the local `SoundHubMarketingSite` workspace, not the old reconstructed `/tmp/soundhub-firebase-site` tree.

## Live addresses

- Original production site: <https://soundhub-by-black-lion-studios.web.app/>.
- Added site alias: <https://soundhub-blsdesktop.web.app/>. It was cloned from the original site before the Mac release was added, so the original site is the current source of truth for Mac downloads.
- Windows online guide: <https://soundhub-by-black-lion-studios.web.app/guide.html>.
- Windows 1.0.1 PDF guide: <https://soundhub-by-black-lion-studios.web.app/SoundHub-User-Guide-1.0.1.pdf>.
- Mac online guide: <https://soundhub-by-black-lion-studios.web.app/mac-guide.html>.
- Mac PDF guide: <https://soundhub-by-black-lion-studios.web.app/SoundHub-Mac-User-Guide.pdf>.
- Mac installation manager ZIP: <https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-macOS-1.1.0.zip>.

## Firebase hosting

- Project: `black-lion-media-studio` (Black Lion Studios).
- Firebase CLI account used: `blacklionmediastudio@gmail.com`.
- Original site ID: `soundhub-by-black-lion-studios`.
- Alias site ID: `soundhub-blsdesktop`.
- The attempted `soundhub-bls` site was deleted. Firebase states that its site ID cannot be reactivated; do not try to reuse it.

## Historical Mac build distribution

- Built universal `x86_64` + `arm64` from `macos/SoundHub/Sources` with Command Line Tools because full Xcode/`xcodebuild` is not installed on this Mac.
- Previous app bundle version: `1.0.1` (build 2); current app bundle version: `1.0.2` (build 3); target minimum: macOS 13.
- Current package: `SoundHub-macOS.zip` (the prior `SoundHub-macOS-preview.zip` address remains available for compatibility).
- There was no Developer ID signing identity available. The package is ad-hoc signed and not Apple-notarized. The website and included README disclose this and explain the first-open Gatekeeper step.
- On 2026-11-16, the universal `x86_64` + `arm64` app was rebuilt from current Swift sources and deployed to the **original** production site. At that time, the download card described version `1.0.1` as a preview; existing Windows downloads, guides, and legal pages were preserved.
- The deployed ZIP SHA-256 is `c53581a2caa77345fcb8800af32d7e0684db9e7c35d99ac1df19f0a09d3cb174`. The deployed ZIP matched the staged build and passed archive integrity verification. Homepage, Mac ZIP, Windows guide/PDF, and Mac guide/PDF returned HTTP 200 after deployment.
- The separate marketing-site source workspace is not present locally. Before the 1.0.2 deployment, the 36-file Hosting tree was reconstructed from the live site under `/tmp/soundhub-firebase-site`; existing Windows, legal, guide, and media routes were preserved.

## Source notes

- Website/app repo: <https://github.com/ghostventure/soundcloud-desktop>.
- Its `docs/PUBLIC-WEBSITE.md` is the public-site operations note. The marketing-site source workspace named there was not found on this Mac.

## SoundHub for Mac 1.0.2

- Version `1.0.2` (build 3), universal Intel + Apple silicon, requires macOS 13 or later.
- Adds public SoundCloud track discovery in Explore, paged search results, and optional JPG/PNG cover art on uploads (2 MB maximum).
- Audio uploads remain streamed from disk; the update does not change the existing SoundCloud account requirements.
- The release is ad-hoc signed and not Apple-notarized. Production availability does not indicate Apple notarization.
- The Firebase Hosting source tree was reconstructed from the current live site before deployment; the site root and existing Windows/legal pages were preserved.
- The universal 1.0.2 app was built from the current Xcode project and originally packaged as `SoundHub-macOS-preview.zip`; SHA-256: `0a2828ce3b808a056074a9d13a73abfe9f86f7640a9a95494ad0e778d99e5537`. The production-facing alias is `SoundHub-macOS.zip`.
- The online Mac guide and its PDF now include Explore and optional cover art upload instructions.
- The homepage Mac release card calls out Explore's public catalog search, paging, SoundHub playback, personal playlists, and optional JPG/PNG cover art up to 2 MB; the download action names version 1.0.2.
- Published to the original Firebase Hosting site on 2026-12-22. Homepage, Mac guide, Mac PDF, Mac ZIP, Windows guide, Legal Center, Privacy, CSS, and JavaScript returned HTTP 200 after deployment. The downloaded Mac ZIP passed archive integrity checks and contains universal `x86_64` + `arm64` version 1.0.2 (build 3).

- Day and night themes are available across the homepage, guides, and legal pages. The switch follows the operating-system appearance until a visitor chooses a mode, then stores that preference locally.

## Homepage simplification · 2026-12-23

- Reworked the homepage around a plain product promise, three concrete uses, optional SoundCloud connection, version downloads, and a short FAQ.
- Removed the duplicate deep-dive, manifesto, and workflow blocks from the homepage so the same feature claims are not repeated.
- Replaced the high-saturation palette with a calmer neutral/sage scheme in both day and night themes. The theme switch follows system appearance until a visitor picks a mode and then remembers that choice across the site.
- Restored the original pixel-art gallery in a framed, responsive hero panel so the simplified homepage keeps SoundHub’s recognizable artwork.
- Applied the calmer day/night palette and simpler card, navigation, and typography treatment to the user guide and policy pages. Added the original gallery artwork to the Windows guide and corrected its homepage section links to match the current navigation.
- Updated the Mac download card and Windows guide to describe SoundHub for Mac as a release, removed preview wording for that product, and added `/downloads/SoundHub-macOS.zip` while retaining the earlier download URL.
