# SoundHub in Visual Studio Code

Open the repository root in VS Code. The `.vscode` workspace contains tasks for building and running the macOS app and checking the Express backend’s JavaScript syntax.

## Requirements

- macOS 13 or later for the app.
- Xcode with the macOS SDK. The scripts look for Xcode in `/Applications`, then `~/Downloads/Xcode.app`, then the selected developer directory. If Xcode is installed elsewhere, set `DEVELOPER_DIR` to its `Contents/Developer` folder in the VS Code environment.
- Node.js 20 or later for the backend syntax task and Express service.

## Run a task

1. In VS Code, open **Terminal → Run Task…** or press **⇧⌘P** and choose **Tasks: Run Task**.
2. Choose **SoundHub: Build macOS app**, **SoundHub: Run macOS app**, **SoundHub: Build macOS bootstrap manager ZIP**, or **SoundHub: Check backend syntax**.
3. The default derived data location is under the system temporary directory. Override it with `SOUNDHUB_DERIVED_DATA` if you want a different build location.

The run task uses a local ad-hoc signature so the debug app can launch. That signature does not identify Black Lion Studios and is not suitable for distribution. Production signing and notarization remain separate release steps.

The bootstrap manager task packages only `SoundHub Installer.app`. It fetches and verifies the Mac DMG from GitHub when launched; it does not bundle the SoundHub app payload.

The Xcode project remains the source of truth for Swift build settings and native debugging. VS Code provides repository navigation, editing, and repeatable build/run tasks; use Xcode when you need its native debugger, signing, or archive tools.
