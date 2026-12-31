# SoundHub macOS bootstrap manager

The bootstrap manager is a small standalone macOS app. It does not bundle `SoundHub.app`. At launch it requests the latest published stable release from GitHub, locates the DMG asset, downloads it, and verifies the file against the asset's SHA-256 digest in GitHub release metadata. If metadata or the digest is missing or does not match, it stops without installing anything.

After verification, the manager asks the user to choose **Install** or **Later**. Installation mounts the verified DMG read-only and checks that it contains the `org.soundhub.mac` app bundle. It stages that app and replaces `/Applications/SoundHub.app` using macOS's standard administrator authorization dialog. If the user cancels authorization, the existing app is left in place. SoundHub must be quit before updating.

The manager never launches the downloaded app before the user approves installation and never clears quarantine or disables Gatekeeper. After the authorized copy succeeds, it opens SoundHub; SoundHub's own first-run Terms and Privacy acknowledgement remains active and macOS security checks are not bypassed. The window also keeps an **Open SoundHub** button in case the automatic launch does not succeed.

The public download is the manager-only ZIP hosted on Firebase at <https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-macOS-1.1.0.zip>. The manager fetches the separate app DMG from the fixed `ghostventure/SoundHub` GitHub release; it does not direct musicians to the release page. The current app payload is `SoundHub-macOS-1.1.0-build1.dmg` in release `v1.1.0`.

Build and package a universal `arm64` + `x86_64` manager-only ZIP with:

```sh
./scripts/build-bootstrap-manager.sh
```

Output is `dist/SoundHub-Installation-Manager-macOS-1.1.0.zip` with a `.sha256` file. The manager is ad-hoc signed for local launching and is not notarized. A SHA-256 digest from GitHub release metadata confirms the asset bytes match that metadata; it does not establish a publisher signature or identity. The actual SoundHub DMG is not part of the ZIP. See the cross-platform [installation flow](https://github.com/ghostventure/soundcloud-desktop/blob/main/docs/INSTALLATION-FLOW.md) for how the website manager retrieves and installs SoundHub.
