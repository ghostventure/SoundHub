# macOS release process

This runbook describes how to build and publish the native SoundHub Mac app. Firebase hosts the small Installation Manager; GitHub Releases hosts the DMG that the manager installs and the app update flow checks.

## 1. Set the app version

Update `CFBundleShortVersionString` in `macos/SoundHub/Info.plist` and `CURRENT_PROJECT_VERSION` in `macos/SoundHub/SoundHub.xcodeproj/project.pbxproj`. Keep the release tag as `vX.Y.Z`, and use a build number that matches `CFBundleVersion`.

Update the release notes, Mac user guide, and any website copy that names the current app version. Update `macos/SoundHubBootstrap/Info.plist` to the manager release version and build number. The public manager ZIP is versioned separately from the app DMG, but this release keeps both at 1.1.0.

## 2. Build a universal Release app

Use a full Xcode installation. From the repository root:

```sh
export DEVELOPER_DIR="/path/to/Xcode.app/Contents/Developer"
xcodebuild \
  -project macos/SoundHub/SoundHub.xcodeproj \
  -scheme SoundHub \
  -configuration Release \
  -derivedDataPath build/DerivedData \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  build
```

The app is `build/DerivedData/Build/Products/Release/SoundHub.app`. Check the bundle version and executable architectures before packaging:

```sh
APP="build/DerivedData/Build/Products/Release/SoundHub.app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist"
lipo -info "$APP/Contents/MacOS/SoundHub"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=2 "$APP" 2>&1
```

The production app has been ad-hoc signed and not notarized by Apple; state that accurately in the release notes and user-facing installation instructions.

## 3. Package and checksum the DMG

Create the versioned DMG and SHA-256 sidecar in `dist/`:

```sh
mkdir -p dist
hdiutil create \
  -volname "SoundHub X.Y.Z" \
  -srcfolder "build/DerivedData/Build/Products/Release/SoundHub.app" \
  -ov -format UDZO \
  "dist/SoundHub-macOS-X.Y.Z-buildN.dmg"
shasum -a 256 "dist/SoundHub-macOS-X.Y.Z-buildN.dmg" \
  > "dist/SoundHub-macOS-X.Y.Z-buildN.dmg.sha256"
```

Replace `X.Y.Z` and `N` with the app version and build. Mount the DMG and confirm it contains the intended app; verify the app version, both CPU architectures, and ad-hoc code signature. Compare the sidecar hash with the DMG before uploading.

## 4. Publish the stable GitHub release

Commit and push the source and release notes. For a new version, create the stable GitHub release in `ghostventure/SoundHub` with the versioned DMG and its `.sha256` sidecar. For example, after setting `VERSION`, `BUILD`, and `NOTES` to the release values:

```sh
TAG="v${VERSION}"
DMG="dist/SoundHub-macOS-${VERSION}-build${BUILD}.dmg"
gh release create "$TAG" "$DMG" "$DMG.sha256" \
  --repo ghostventure/SoundHub \
  --target "$(git rev-parse HEAD)" \
  --title "SoundHub macOS ${VERSION} (Build ${BUILD})" \
  --notes-file "$NOTES" \
  --latest
```

Mark the release stable and set it as latest so `/releases/latest` resolves to this version. Do not treat a source tag by itself as a published release.

After publication, inspect GitHub's release JSON: verify `draft=false`, `prerelease=false`, tag, both asset names, sizes, and the DMG SHA-256 digest. The Mac app update check and Firebase manager both rely on the stable release and its DMG metadata.

## 5. Verify the website and updater path

The public website should link to the Firebase Mac Installation Manager ZIP and its checksum. Build the universal manager ZIP with `./scripts/build-bootstrap-manager.sh`; the script reads its version from `macos/SoundHubBootstrap/Info.plist` and writes the ZIP and checksum in `dist/`. Copy that manager ZIP and sidecar to the marketing site under `/downloads/`, update homepage, Mac guide, FAQ, and Firebase deployment notes, then deploy Hosting. The manager downloads the latest stable DMG from GitHub, verifies its SHA-256 and size, then offers **Install** or **Later**. Keep the full app DMG on GitHub rather than copying it to Firebase.

Download the live versioned manager ZIP and compare its SHA-256 with the Firebase sidecar. Confirm the manager bundle reports the intended manager version and build. Confirm the live homepage, Mac guide, and FAQ show the current app version. Confirm GitHub's `/releases/latest` route returns `vX.Y.Z`, and that the release DMG's downloaded hash matches the sidecar and GitHub digest. Keep SoundHub closed during installation.
