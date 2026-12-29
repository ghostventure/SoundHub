import AppKit
import CryptoKit
import Foundation
import SwiftUI

private struct GitHubRelease: Decodable {
    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let author: GitHubUser
    let assets: [GitHubAsset]

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft
        case prerelease
        case author
        case assets
    }
}

private struct GitHubUser: Decodable {
    let login: String
}

private struct GitHubAsset: Decodable {
    let name: String
    let browserDownloadURL: URL
    let digest: String?
    let size: Int64

    private enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case digest
        case size
    }
}

private struct InstallOffer {
    let version: String
    let assetName: String
    let digest: String
    let localDMG: URL
    let installedVersion: String?
}

@MainActor
private final class BootstrapModel: ObservableObject {
    enum Phase: Equatable {
        case checking
        case ready
        case installing
        case installed
        case failed
    }

    @Published private(set) var phase: Phase = .checking
    @Published private(set) var message = "Checking the latest stable release…"
    @Published private(set) var offer: InstallOffer?
    @Published private(set) var errorMessage: String?

    private let releaseAPI = URL(string: "https://api.github.com/repos/ghostventure/SoundHub/releases/latest")!
    private let releasePrefix = "/ghostventure/SoundHub/releases/download/"
    private let approvedAssetHosts: Set<String> = [
        "github.com",
        "release-assets.githubusercontent.com",
        "objects.githubusercontent.com"
    ]
    private let applicationURL = URL(fileURLWithPath: "/Applications/SoundHub.app", isDirectory: true)
    private var verifiedDMG: URL?

    func checkForLatestRelease() async {
        phase = .checking
        offer = nil
        errorMessage = nil
        message = "Checking GitHub for the latest stable Mac release…"

        do {
            var request = URLRequest(url: releaseAPI)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("SoundHubBootstrap/1.0", forHTTPHeaderField: "User-Agent")
            let (releaseData, releaseResponse) = try await URLSession.shared.data(for: request)
            guard let httpResponse = releaseResponse as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                throw BootstrapError.githubRequestFailed
            }

            let release = try JSONDecoder().decode(GitHubRelease.self, from: releaseData)
            guard !release.draft, !release.prerelease else { throw BootstrapError.noStableRelease }
            guard release.tagName.range(of: "^v[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil else {
                throw BootstrapError.invalidReleaseTag
            }
            guard release.author.login.caseInsensitiveCompare("ghostventure") == .orderedSame else {
                throw BootstrapError.unauthorizedPublisher
            }
            let matchingDMGs = release.assets.filter {
                $0.name.hasPrefix("SoundHub-macOS-") && $0.name.lowercased().hasSuffix(".dmg")
            }
            guard matchingDMGs.count == 1, let dmg = matchingDMGs.first else {
                throw BootstrapError.invalidDiskImageCount
            }
            guard let digest = validatedDigest(dmg.digest) else { throw BootstrapError.missingDigest }
            guard dmg.size > 0, dmg.size <= 2_000_000_000 else { throw BootstrapError.invalidAssetSize }
            guard dmg.browserDownloadURL.scheme?.lowercased() == "https",
                  dmg.browserDownloadURL.host?.lowercased() == "github.com",
                  dmg.browserDownloadURL.path.hasPrefix(releasePrefix) else {
                throw BootstrapError.untrustedAssetURL
            }

            message = "Downloading and verifying SoundHub \(release.tagName)…"
            var downloadRequest = URLRequest(url: dmg.browserDownloadURL)
            downloadRequest.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
            let (temporaryURL, downloadResponse) = try await URLSession.shared.download(for: downloadRequest)
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            guard let downloadHTTP = downloadResponse as? HTTPURLResponse,
                  (200..<300).contains(downloadHTTP.statusCode) else {
                throw BootstrapError.downloadFailed
            }
            guard let finalURL = downloadResponse.url,
                  finalURL.scheme?.lowercased() == "https",
                  approvedAssetHosts.contains(finalURL.host?.lowercased() ?? "") else {
                throw BootstrapError.untrustedRedirect
            }

            let attributes = try FileManager.default.attributesOfItem(atPath: temporaryURL.path)
            let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard fileSize == dmg.size else { throw BootstrapError.assetSizeMismatch }
            if downloadResponse.expectedContentLength > 0,
               downloadResponse.expectedContentLength != dmg.size {
                throw BootstrapError.assetSizeMismatch
            }
            guard try sha256(of: temporaryURL) == digest else { throw BootstrapError.digestMismatch }

            let cacheDirectory = try Self.cacheDirectory()
            let cachedDMG = cacheDirectory.appendingPathComponent(dmg.name, isDirectory: false)
            try? FileManager.default.removeItem(at: cachedDMG)
            try FileManager.default.moveItem(at: temporaryURL, to: cachedDMG)
            verifiedDMG = cachedDMG
            offer = InstallOffer(
                version: release.tagName,
                assetName: dmg.name,
                digest: digest,
                localDMG: cachedDMG,
                installedVersion: Self.installedVersion(at: applicationURL)
            )
            message = "The release checksum matches GitHub’s SHA-256 metadata."
            phase = .ready
        } catch {
            errorMessage = error.localizedDescription
            phase = .failed
        }
    }

    func install() async {
        guard let offer, verifiedDMG == offer.localDMG else { return }
        phase = .installing
        message = "Preparing the verified disk image…"
        errorMessage = nil

        do {
            guard !NSWorkspace.shared.runningApplications.contains(where: {
                $0.bundleIdentifier == "org.soundhub.mac"
            }) else { throw BootstrapError.quitSoundHubFirst }

            let mountPoint = FileManager.default.temporaryDirectory
                .appendingPathComponent("SoundHubInstaller-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            defer {
                _ = try? Self.runProcess("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
                try? FileManager.default.removeItem(at: mountPoint)
            }

            let mountResult = try Self.runProcess("/usr/bin/hdiutil", [
                "attach", "-readonly", "-nobrowse", "-mountpoint", mountPoint.path, offer.localDMG.path
            ])
            guard mountResult.status == 0 else { throw BootstrapError.mountFailed(mountResult.output) }

            let mountedApp = mountPoint.appendingPathComponent("SoundHub.app", isDirectory: true)
            guard FileManager.default.fileExists(atPath: mountedApp.path),
                  let mountedBundle = Bundle(url: mountedApp),
                  mountedBundle.bundleIdentifier == "org.soundhub.mac" else {
                throw BootstrapError.invalidApplicationBundle
            }

            let stagingURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("SoundHub-Staged-\(UUID().uuidString).app", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: stagingURL) }
            try FileManager.default.copyItem(at: mountedApp, to: stagingURL)
            guard let stagedBundle = Bundle(url: stagingURL),
                  stagedBundle.bundleIdentifier == "org.soundhub.mac" else {
                try? FileManager.default.removeItem(at: stagingURL)
                throw BootstrapError.invalidApplicationBundle
            }

            message = "Waiting for macOS authorization to install in /Applications…"
            let destination = applicationURL
            try await Task.detached(priority: .userInitiated) {
                try Self.installWithSystemAuthorization(stagedApp: stagingURL, destination: destination)
            }.value
            let didOpen = NSWorkspace.shared.open(applicationURL)
            phase = .installed
            message = didOpen
                ? "SoundHub \(offer.version) is installed and open. Its own first-run legal acknowledgement remains in place."
                : "SoundHub \(offer.version) is installed. Choose Open SoundHub to continue to its own first-run legal acknowledgement."
        } catch {
            errorMessage = error.localizedDescription
            phase = .failed
        }
    }

    func openSoundHub() {
        NSWorkspace.shared.open(applicationURL)
    }

    private static func cacheDirectory() throws -> URL {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw BootstrapError.cacheUnavailable
        }
        let directory = caches.appendingPathComponent("SoundHubBootstrap", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func installedVersion(at url: URL) -> String? {
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == "org.soundhub.mac" else { return nil }
        let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle.infoDictionary?["CFBundleVersion"] as? String
        return build.map { "\(version) (build \($0))" } ?? version
    }

    private func validatedDigest(_ value: String?) -> String? {
        guard let value, value.hasPrefix("sha256:") else { return nil }
        let hex = String(value.dropFirst("sha256:".count)).lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    private func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func installWithSystemAuthorization(stagedApp: URL, destination: URL) throws {
        let token = UUID().uuidString
        let parent = destination.deletingLastPathComponent().path
        let stagePath = "\(parent)/.SoundHub-install-\(token).app"
        let backupPath = "\(parent)/.SoundHub-backup-\(token).app"
        let command = [
            "/usr/bin/ditto --rsrc --extattr --acl \(shellQuote(stagedApp.path)) \(shellQuote(stagePath))",
            "if [ -e \(shellQuote(destination.path)) ]; then /bin/mv \(shellQuote(destination.path)) \(shellQuote(backupPath)); fi",
            "if /bin/mv \(shellQuote(stagePath)) \(shellQuote(destination.path)); then /bin/rm -rf \(shellQuote(backupPath)) 2>/dev/null || true; else if [ -e \(shellQuote(backupPath)) ]; then /bin/mv \(shellQuote(backupPath)) \(shellQuote(destination.path)); fi; exit 1; fi"
        ].joined(separator: " && ")
        let appleScript = "do shell script \(appleScriptQuote(command)) with administrator privileges with prompt \(appleScriptQuote("SoundHub Installer needs permission to install or update SoundHub in /Applications."))"

        var scriptError: NSDictionary?
        guard let script = NSAppleScript(source: appleScript) else { throw BootstrapError.authorizationUnavailable }
        _ = script.executeAndReturnError(&scriptError)
        if let scriptError {
            let number = scriptError[NSAppleScript.errorNumber] as? Int ?? 0
            if number == -128 { throw BootstrapError.authorizationCancelled }
            let message = scriptError[NSAppleScript.errorMessage] as? String ?? "The authorized copy operation failed."
            throw BootstrapError.installFailed(message)
        }
    }

    nonisolated private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    nonisolated private static func appleScriptQuote(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    private static func runProcess(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

private enum BootstrapError: LocalizedError {
    case githubRequestFailed
    case noStableRelease
    case invalidReleaseTag
    case unauthorizedPublisher
    case noDiskImage
    case invalidDiskImageCount
    case missingDigest
    case untrustedAssetURL
    case untrustedRedirect
    case downloadFailed
    case invalidAssetSize
    case assetSizeMismatch
    case digestMismatch
    case cacheUnavailable
    case mountFailed(String)
    case invalidApplicationBundle
    case quitSoundHubFirst
    case authorizationUnavailable
    case authorizationCancelled
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .githubRequestFailed: "GitHub did not return release metadata successfully."
        case .noStableRelease: "No published stable Mac release is available."
        case .invalidReleaseTag: "The latest release tag is not a stable version tag."
        case .unauthorizedPublisher: "The release was not published by the expected GitHub account."
        case .noDiskImage: "The latest stable release does not contain a SoundHub Mac disk image."
        case .invalidDiskImageCount: "The latest release must contain exactly one matching SoundHub Mac disk image."
        case .missingDigest: "GitHub did not provide valid SHA-256 metadata for the disk image. Installation stopped."
        case .untrustedAssetURL: "The release asset URL did not match the official SoundHub GitHub release path."
        case .untrustedRedirect: "The disk image download redirected to an unapproved host or non-HTTPS URL."
        case .downloadFailed: "The disk image download did not complete successfully."
        case .invalidAssetSize: "The downloaded disk image has an invalid size."
        case .assetSizeMismatch: "The downloaded disk image size does not match GitHub release metadata."
        case .digestMismatch: "The disk image SHA-256 does not match GitHub release metadata. Installation stopped."
        case .cacheUnavailable: "The macOS user cache directory is not available."
        case .mountFailed(let output): "macOS could not mount the verified disk image. \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .invalidApplicationBundle: "The disk image does not contain the expected SoundHub app bundle."
        case .quitSoundHubFirst: "Quit SoundHub before installing or updating it. Your current app is still untouched."
        case .authorizationUnavailable: "macOS could not present its administrator authorization dialog."
        case .authorizationCancelled: "Installation was cancelled in the macOS authorization dialog."
        case .installFailed(let message): "macOS could not install SoundHub. \(message)"
        }
    }
}

@main
struct SoundHubBootstrapApp: App {
    var body: some Scene {
        WindowGroup {
            BootstrapWindow()
                .frame(minWidth: 520, minHeight: 390)
        }
        .windowResizability(.contentSize)
    }
}

private struct BootstrapWindow: View {
    @StateObject private var model = BootstrapModel()

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SoundHub Installer")
                        .font(.title2.weight(.semibold))
                    Text("Downloads the latest Mac release from GitHub")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            Group {
                switch model.phase {
                case .checking:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(model.message).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 150)
                case .ready:
                    readyContent
                case .installing:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(model.message).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 150)
                case .installed:
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Installation complete", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                        Text(model.message)
                        Text("On first launch, SoundHub will show its own Terms and Privacy acknowledgement before you can continue.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
                case .failed:
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Unable to continue", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text(model.errorMessage ?? "An unexpected error occurred.")
                            .textSelection(.enabled)
                        Text("No app was installed. GitHub SHA-256 metadata is required; the manager will not install an unverified download.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
                }
            }

            Divider()

            HStack {
                Text("The manager contains no SoundHub.app payload.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                controls
            }
        }
        .padding(24)
        .task { await model.checkForLatestRelease() }
    }

    @ViewBuilder
    private var readyContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Verified stable release available", systemImage: "checkmark.shield.fill")
                .font(.headline)
                .foregroundStyle(.green)
            if let offer = model.offer {
                Text("\(offer.version) · \(offer.assetName)")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                if let installed = offer.installedVersion {
                    Text("Currently installed: \(installed)")
                        .foregroundStyle(.secondary)
                }
                Text("SHA-256: \(offer.digest)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Text("Install or update SoundHub in /Applications? macOS will ask for administrator authorization if needed. After you approve Install, the manager opens SoundHub; its own legal acknowledgement and macOS security checks remain active.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
    }

    @ViewBuilder
    private var controls: some View {
        switch model.phase {
        case .ready:
            Button("Later") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut(.cancelAction)
            Button("Install") { Task { await model.install() } }
                .keyboardShortcut(.defaultAction)
        case .installed:
            Button("Later") { NSApplication.shared.terminate(nil) }
            Button("Open SoundHub") { model.openSoundHub() }
                .keyboardShortcut(.defaultAction)
        case .failed:
            Button("Later") { NSApplication.shared.terminate(nil) }
            Button("Try Again") { Task { await model.checkForLatestRelease() } }
                .keyboardShortcut(.defaultAction)
        case .checking, .installing:
            Button("Later") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut(.cancelAction)
                .disabled(model.phase == .installing)
        }
    }
}
