# SoundHub for macOS 1.1.0 (Build 1)

Universal release for Intel and Apple silicon Macs. Requires macOS 13 or later.

## What changed

- SoundHub now checks GitHub for a newer stable Mac release at startup, at most once every 24 hours.
- When an update is available, SoundHub offers **Accept** and **Decline**. Accept opens the official Firebase Installation Manager; Decline dismisses that release.
- The Installation Manager fetches the latest stable DMG from this repository, verifies its SHA-256 digest from GitHub release metadata, and asks before installation.

## Installation

Download the macOS Installation Manager from the [SoundHub website](https://soundhub-by-black-lion-studios.web.app/). Open it and follow the prompts. Keep SoundHub closed while installing an update. You do not need to browse GitHub to install SoundHub.

## Release assets

- `SoundHub-macOS-1.1.0-build1.dmg` — universal application disk image.
- `SoundHub-macOS-1.1.0-build1.dmg.sha256` — SHA-256 checksum sidecar.

The DMG is ad-hoc signed and has not been notarized by Apple. macOS may display a security warning. Only use a copy obtained through the official SoundHub website or this repository.

## Repeat the release process

See the [macOS release process](MACOS-RELEASE-PROCESS.md) for the version, universal build, DMG checksum, GitHub release, and live website verification steps.
