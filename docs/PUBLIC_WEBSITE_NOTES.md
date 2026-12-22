# SoundHub website and Mac preview notes

## Live addresses

- Original production site: <https://soundhub-by-black-lion-studios.web.app/>.
- Added site alias: <https://soundhub-blsdesktop.web.app/>. It was cloned from the original site before the Mac preview was added, so the original site is the current source of truth for Mac downloads.
- Windows online guide: <https://soundhub-by-black-lion-studios.web.app/guide.html>.
- Windows 1.0.1 PDF guide: <https://soundhub-by-black-lion-studios.web.app/SoundHub-User-Guide-1.0.1.pdf>.
- Mac online guide: <https://soundhub-by-black-lion-studios.web.app/mac-guide.html>.
- Mac PDF guide: <https://soundhub-by-black-lion-studios.web.app/SoundHub-Mac-User-Guide.pdf>.
- Mac app ZIP: <https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-macOS-preview.zip>.

## Firebase hosting

- Project: `black-lion-media-studio` (Black Lion Studios).
- Firebase CLI account used: `blacklionmediastudio@gmail.com`.
- Original site ID: `soundhub-by-black-lion-studios`.
- Alias site ID: `soundhub-blsdesktop`.
- The attempted `soundhub-bls` site was deleted. Firebase states that its site ID cannot be reactivated; do not try to reuse it.

## Mac build distribution

- Built universal `x86_64` + `arm64` from `macos/SoundHub/Sources` with Command Line Tools because full Xcode/`xcodebuild` is not installed on this Mac.
- Current app bundle version: `1.0.1` (build 2); target minimum: macOS 13.
- Package: `SoundHub-macOS-preview.zip`.
- There was no Developer ID signing identity available. The package is ad-hoc signed and not Apple-notarized. The website and included README disclose this and explain the first-open Gatekeeper step.
- On 2026-11-16, the universal `x86_64` + `arm64` app was rebuilt from current Swift sources and deployed to the **original** production site. The download card now displays preview version `1.0.1`; existing Windows downloads, guides, and legal pages were preserved.
- The deployed ZIP SHA-256 is `c53581a2caa77345fcb8800af32d7e0684db9e7c35d99ac1df19f0a09d3cb174`. The deployed ZIP matched the staged build and passed archive integrity verification. Homepage, Mac ZIP, Windows guide/PDF, and Mac guide/PDF returned HTTP 200 after deployment.
- The public site source workspace is not present locally. The deployment staging copy was reconstructed from the live site at `/private/tmp/soundhub-build/site/public`, with Firebase Hosting config at `/private/tmp/soundhub-build/site-firebase.json`.

## Source notes

- Website/app repo: <https://github.com/ghostventure/soundcloud-desktop>.
- Its `docs/PUBLIC-WEBSITE.md` is the public-site operations note. The marketing-site source workspace named there was not found on this Mac.
