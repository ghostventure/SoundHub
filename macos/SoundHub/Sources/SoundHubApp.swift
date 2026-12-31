import SwiftUI
import AVFoundation
import AppKit
import Darwin
import UniformTypeIdentifiers

@main
struct SoundHubApp: App {
    @NSApplicationDelegateAdaptor(SoundHubSingleInstanceDelegate.self) private var singleInstanceDelegate
    @StateObject private var viewModel = SoundHubViewModel()
    @StateObject private var soundCloudAccount = SoundCloudAccountModel()
    @StateObject private var updateManager = SoundHubUpdateManager()

    var body: some Scene {
        WindowGroup {
            SoundHubWindow()
                .environmentObject(viewModel)
                .environmentObject(soundCloudAccount)
                .frame(minWidth: 980, minHeight: 680)
                .preferredColorScheme(.dark)
                .task { await updateManager.checkAutomatically() }
                .alert("SoundHub update available", isPresented: $updateManager.isShowingUpdate) {
                    Button("Decline", role: .cancel) { updateManager.declineUpdate() }
                    Button("Accept") { updateManager.acceptUpdate() }
                } message: {
                    Text(updateManager.updateMessage)
                }
        }
        .windowStyle(.titleBar)
        .commands {
            SoundHubCommands()
        }
    }
}

private struct SoundHubGitHubRelease: Decodable {
    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let author: SoundHubGitHubUser

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft
        case prerelease
        case author
    }
}

private struct SoundHubGitHubUser: Decodable {
    let login: String
}

@MainActor
private final class SoundHubUpdateManager: ObservableObject {
    @Published var isShowingUpdate = false
    @Published private(set) var updateMessage = ""

    private let releaseURL = URL(string: "https://api.github.com/repos/ghostventure/SoundHub/releases/latest")!
    private let installerURL = URL(string: "https://soundhub-by-black-lion-studios.web.app/downloads/SoundHub-Installation-Manager-macOS-1.1.0.zip")!
    private let lastCheckKey = "SoundHubLastGitHubUpdateCheck"
    private let dismissedTagKey = "SoundHubDismissedGitHubUpdateTag"
    private var checkedThisLaunch = false
    private var availableTag: String?

    func checkAutomatically() async {
        guard !checkedThisLaunch else { return }
        checkedThisLaunch = true

        let defaults = UserDefaults.standard
        if let lastCheck = defaults.object(forKey: lastCheckKey) as? Date,
           Date().timeIntervalSince(lastCheck) < 24 * 60 * 60 {
            return
        }
        defaults.set(Date(), forKey: lastCheckKey)

        var request = URLRequest(url: releaseURL, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SoundHub-macOS/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else { return }
            let release = try JSONDecoder().decode(SoundHubGitHubRelease.self, from: data)
            guard !release.draft,
                  !release.prerelease,
                  release.author.login.caseInsensitiveCompare("ghostventure") == .orderedSame,
                  Self.isValidVersion(release.tagName),
                  let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                  Self.isNewer(release.tagName, than: installedVersion),
                  defaults.string(forKey: dismissedTagKey) != release.tagName else { return }

            availableTag = release.tagName
            updateMessage = "SoundHub \(release.tagName) is available. Accept opens the official installer download. The installer verifies the release and asks before installing; quit SoundHub before choosing Install. Decline dismisses this version."
            isShowingUpdate = true
        } catch {
            // Update checks are optional; network or GitHub failures should not interrupt startup.
        }
    }

    func declineUpdate() {
        if let availableTag {
            UserDefaults.standard.set(availableTag, forKey: dismissedTagKey)
        }
        isShowingUpdate = false
    }

    func acceptUpdate() {
        isShowingUpdate = false
        NSWorkspace.shared.open(installerURL)
    }

    private static func isValidVersion(_ value: String) -> Bool {
        versionComponents(value) != nil
    }

    private static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard let candidateParts = versionComponents(candidate),
              let installedParts = versionComponents(installed) else { return false }
        for (candidatePart, installedPart) in zip(candidateParts, installedParts) {
            if candidatePart != installedPart { return candidatePart > installedPart }
        }
        return false
    }

    private static func versionComponents(_ value: String) -> [Int]? {
        let normalized = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = normalized.split(separator: ".")
        guard parts.count == 3 else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == 3 else { return nil }
        return values
    }
}

private struct SoundHubSearchFocusKey: FocusedValueKey {
    typealias Value = FocusState<Bool>.Binding
}

private struct SoundHubPlaybackActions {
    let toggle: () -> Void
    let previous: () -> Void
    let next: () -> Void
}

private struct SoundHubPlaybackActionsKey: FocusedValueKey {
    typealias Value = SoundHubPlaybackActions
}

private struct SoundHubMenuActions {
    let canCreateSong: Bool
    let canUseSoundCloud: Bool
    let canDownloadSelectedAudio: Bool
    let isSoundCloudConnected: Bool
    let createSong: () -> Void
    let newPlaylist: () -> Void
    let uploadTrack: () -> Void
    let refreshSoundCloud: () -> Void
    let downloadSelectedAudio: () -> Void
    let openProfile: () -> Void
    let openMyHub: () -> Void
    let openSoundCloud: () -> Void
    let connectSoundCloud: () -> Void
    let signOutSoundCloud: () -> Void
    let showQuickActions: () -> Void
}

private struct SoundHubMenuActionsKey: FocusedValueKey {
    typealias Value = SoundHubMenuActions
}

private struct SoundHubImportDraft {
    let sourceTitle: String
    let artist: String
    let genre: String
    let description: String
    let permalink: String
}

private extension FocusedValues {
    var soundHubSearchFocused: FocusState<Bool>.Binding? {
        get { self[SoundHubSearchFocusKey.self] }
        set { self[SoundHubSearchFocusKey.self] = newValue }
    }

    var soundHubPlaybackActions: SoundHubPlaybackActions? {
        get { self[SoundHubPlaybackActionsKey.self] }
        set { self[SoundHubPlaybackActionsKey.self] = newValue }
    }

    var soundHubMenuActions: SoundHubMenuActions? {
        get { self[SoundHubMenuActionsKey.self] }
        set { self[SoundHubMenuActionsKey.self] = newValue }
    }
}

private struct SoundHubCommands: Commands {
    @FocusedValue(\.soundHubSearchFocused) private var searchFocus
    @FocusedValue(\.soundHubPlaybackActions) private var playbackActions
    @FocusedValue(\.soundHubMenuActions) private var menuActions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New SoundHub Song…") { menuActions?.createSong() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(menuActions?.canCreateSong != true)
            Button("New SoundCloud Playlist…") { menuActions?.newPlaylist() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(menuActions?.canUseSoundCloud != true)
            Button("Upload Track to SoundCloud…") { menuActions?.uploadTrack() }
                .keyboardShortcut("u", modifiers: .command)
                .disabled(menuActions?.canUseSoundCloud != true)

            Divider()

            Button("Download Selected Song Audio…") { menuActions?.downloadSelectedAudio() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(menuActions?.canDownloadSelectedAudio != true)
            Button("Refresh SoundCloud Uploads") { menuActions?.refreshSoundCloud() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(menuActions?.canUseSoundCloud != true)
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { menuActions?.openProfile() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(menuActions == nil)
        }

        CommandGroup(after: .appSettings) {
            Divider()
            Button("Open MyHub") { menuActions?.openMyHub() }
                .disabled(menuActions == nil)
            Button("Open SoundCloud Library") { menuActions?.openSoundCloud() }
                .disabled(menuActions == nil)
            if menuActions?.isSoundCloudConnected == true {
                Button("Sign Out of SoundCloud", role: .destructive) {
                    menuActions?.signOutSoundCloud()
                }
            } else {
                Button("Connect SoundCloud…") { menuActions?.connectSoundCloud() }
                    .disabled(menuActions == nil)
            }
        }

        CommandGroup(after: .textEditing) {
            Button("Quick Actions…") { menuActions?.showQuickActions() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(menuActions == nil)

            Divider()

            Button("Find in SoundHub") {
                searchFocus?.wrappedValue = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(searchFocus == nil)

            Divider()

            Button("Play or Pause") { playbackActions?.toggle() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(playbackActions == nil)
            Button("Previous Track") { playbackActions?.previous() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(playbackActions == nil)
            Button("Next Track") { playbackActions?.next() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(playbackActions == nil)
        }
    }
}

/// Keeps a single SoundHub process active for the current macOS user.
private final class SoundHubSingleInstanceDelegate: NSObject, NSApplicationDelegate {
    private var lockDescriptor: Int32 = -1

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let dockIcon = NSImage(contentsOfFile: iconPath) {
            NSApp.applicationIconImage = dockIcon
        }

        let bundleID = Bundle.main.bundleIdentifier ?? "org.soundhub.mac"
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let otherInstances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID }

        if let existing = otherInstances.first {
            existing.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            NSApp.terminate(nil)
            return
        }

        guard let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            NSApp.terminate(nil)
            return
        }
        let appSupportURL = supportURL.appendingPathComponent("SoundHub", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: appSupportURL, withIntermediateDirectories: true)
        } catch {
            NSApp.terminate(nil)
            return
        }

        let lockURL = appSupportURL.appendingPathComponent("instance.lock")
        lockDescriptor = Darwin.open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard lockDescriptor >= 0 else {
            NSApp.terminate(nil)
            return
        }

        if flock(lockDescriptor, LOCK_EX | LOCK_NB) != 0 {
            let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first { $0.processIdentifier != currentPID }
            existing?.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard lockDescriptor >= 0 else { return }
        flock(lockDescriptor, LOCK_UN)
        Darwin.close(lockDescriptor)
        lockDescriptor = -1
    }
}

private enum SoundHubPalette {
    static let background = Color(red: 0.055, green: 0.067, blue: 0.075)
    static let sidebar = Color(red: 0.075, green: 0.09, blue: 0.10)
    static let panel = Color(red: 0.105, green: 0.125, blue: 0.13)
    static let raised = Color(red: 0.14, green: 0.16, blue: 0.16)
    static let accent = Color(red: 0.49, green: 0.88, blue: 0.49)
    static let muted = Color.white.opacity(0.58)
}

private struct SoundHubQuickAction: Identifiable {
    let title: String
    let subtitle: String
    let symbol: String
    let shortcut: String?
    let isAvailable: Bool
    let perform: () -> Void

    var id: String { title }
}

private struct SoundHubQuickActionsView: View {
    let actions: [SoundHubQuickAction]
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    @State private var query = ""

    private var matches: [SoundHubQuickAction] {
        let available = actions.filter(\.isAvailable)
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return available }
        return available.filter {
            $0.title.localizedCaseInsensitiveContains(value)
                || $0.subtitle.localizedCaseInsensitiveContains(value)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(SoundHubPalette.accent)
                    .frame(width: 38, height: 38)
                    .background(SoundHubPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Quick Actions").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("Jump to a view or start a task").font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                }
                Spacer()
                Text("⌘K").font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(SoundHubPalette.muted)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(20)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(SoundHubPalette.muted)
                TextField("Search actions…", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { performFirstMatch() }
                    .accessibilityLabel("Search quick actions")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(SoundHubPalette.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear action search")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 20).padding(.bottom, 12)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(matches) { action in
                        Button {
                            dismiss()
                            action.perform()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: action.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(SoundHubPalette.accent)
                                    .frame(width: 30, height: 30)
                                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(action.title).font(.system(size: 12, weight: .semibold))
                                    Text(action.subtitle).font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                                }
                                Spacer(minLength: 8)
                                if let shortcut = action.shortcut {
                                    Text(shortcut).font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(SoundHubPalette.muted)
                                }
                                Image(systemName: "return").font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted.opacity(0.7))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .accessibilityHint(action.subtitle)
                    }
                    if matches.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 22)).foregroundStyle(SoundHubPalette.muted)
                            Text("No matching actions")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Try a page name or task, such as ‘playlist’.")
                                .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 30).padding(.bottom, 22)
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 14)
            }
            .scrollIndicators(.visible)

            HStack {
                Text("Type to filter · Return to run the first result")
                    .font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    .font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 20).padding(.vertical, 11)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
        }
        .background(SoundHubPalette.background)
        .foregroundStyle(.white)
        .onAppear { searchFocused = true }
    }

    private func performFirstMatch() {
        guard let action = matches.first else { return }
        dismiss()
        action.perform()
    }
}

@MainActor
private final class SoundHubViewModel: ObservableObject {
    @Published private(set) var songs: [Song]
    @Published private(set) var favoriteIDs: Set<String>
    @Published private(set) var votes: [String: Int]
    @Published private(set) var createdSongIDs: Set<String>
    @Published private(set) var forkedSongIDs: Set<String>
    @Published private(set) var isSignedIn = false
    @Published private(set) var displayName: String
    @Published private(set) var profileImageURL: String?
    @Published private(set) var profileDetails = SoundHubProfileDetails.empty
    @Published private(set) var remoteUser: SoundHubRemoteUser?
    @Published private(set) var isSyncingMyHub = false
    @Published private(set) var lastMyHubRefreshAt = UserDefaults.standard.object(forKey: "SoundHubMyHubLastRefreshAt") as? Date
    @Published private(set) var profileMessage: String?
    @Published var apiBaseURLText = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL") ?? ""
    @Published private(set) var serviceMessage = "Not connected to a SoundHub server."
    @Published private(set) var isLoadingService = false
    @Published private(set) var isLoadingMoreServiceSongs = false
    @Published private(set) var loadedServicePages = 0
    @Published private(set) var serviceSongCount = 0
    // The legacy Discover page opens on its Hottest (vote count) feed.
    private var serviceSort: SoundHubCatalogSort = .mostLiked
    private var catalogQuery = ""
    private var catalogRequestID = UUID()
    private var serviceConnectionID = UUID()
    private var didStartAfterLegalConsent = false

    private let persistence = SoundHubLocalPersistence()

    var hasConfiguredRemoteService: Bool {
        guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return false }
        return SoundHubRemoteActions.isAllowedServiceURL(url)
    }

    var hasMoreServiceSongs: Bool {
        serviceSongCount > songs.filter { !createdSongIDs.contains($0.id) && !$0.isSample }.count
    }

    var loadedServiceSongCount: Int {
        songs.filter { !createdSongIDs.contains($0.id) && !$0.isSample }.count
    }

    init() {
        if let state = persistence.load() {
            songs = state.songs.filter { !$0.isSample }
            favoriteIDs = state.favoriteIDs
            votes = state.votes
            createdSongIDs = state.createdSongIDs
            forkedSongIDs = state.forkedSongIDs
            displayName = state.displayName
            profileImageURL = state.profileImageURL
            profileDetails = state.profileDetails
        } else {
            songs = []
            favoriteIDs = []
            votes = [:]
            createdSongIDs = []
            forkedSongIDs = []
            displayName = ""
            profileImageURL = nil
            profileDetails = .empty
        }
    }

    func startAfterLegalConsent() {
        guard !didStartAfterLegalConsent else { return }
        didStartAfterLegalConsent = true
        if hasConfiguredRemoteService {
            Task { await restoreRemoteSessionIfAvailable() }
        }
    }

    func authenticateRemotely(username: String, password: String, email: String?, createAccount: Bool) async throws {
        guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { throw SoundHubAPIError.invalidBaseURL }
        let actions = SoundHubRemoteActions(baseURL: url)
        let user = createAccount
            ? try await actions.signup(username: username, password: password, email: email)
            : try await actions.login(username: username, password: password)
        remoteUser = user
        displayName = user.username
        profileImageURL = user.profilePic
        profileDetails = .empty
        isSignedIn = true
        favoriteIDs = []
        votes = [:]
        createdSongIDs = []
        forkedSongIDs = []
        persist()
        do {
            profileDetails = try await actions.profileDetails()
            if profileDetails.email.isEmpty { profileDetails.email = user.email ?? "" }
        } catch {
            profileMessage = "Signed in, but profile details could not sync: \(error.localizedDescription)"
        }
        do {
            try await refreshRemoteMyHub()
        } catch {
            profileMessage = "Signed in, but MyHub could not sync: \(error.localizedDescription)"
        }
    }

    private func restoreRemoteSessionIfAvailable() async {
        guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        do {
            let user = try await SoundHubRemoteActions(baseURL: url).currentUser()
            remoteUser = user
            displayName = user.username
            profileImageURL = user.profilePic
            profileDetails = try await SoundHubRemoteActions(baseURL: url).profileDetails()
            if profileDetails.email.isEmpty { profileDetails.email = user.email ?? "" }
            isSignedIn = true
            favoriteIDs = []
            votes = [:]
            createdSongIDs = []
            forkedSongIDs = []
            try await refreshRemoteMyHub()
        } catch {
            // A missing/expired cookie is normal; the user can sign in again when needed.
        }
    }

    func refreshRemoteMyHub() async throws {
        guard remoteUser != nil,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        isSyncingMyHub = true
        defer { isSyncingMyHub = false }
        let actions = SoundHubRemoteActions(baseURL: url)
        async let created = actions.mySongs()
        async let branches = actions.myBranches()
        async let favorites = actions.myFavorites()
        async let userVotes = actions.myVotes()
        let (createdSongs, branchSongs, favoriteSongs, votedSongs) = try await (created, branches, favorites, userVotes)

        let combined = convertRemoteSongs(createdSongs + branchSongs + favoriteSongs + votedSongs)
        var knownIDs = Set(songs.map(\.id))
        songs.append(contentsOf: combined.filter { knownIDs.insert($0.id).inserted })
        createdSongIDs = Set(createdSongs.map(\.uuid))
        forkedSongIDs = Set(branchSongs.map(\.uuid))
        favoriteIDs = Set(favoriteSongs.map(\.uuid))
        votes = [:]
        for song in votedSongs {
            if let vote = song.vote ?? song.upvote { votes[song.uuid] = vote }
        }
        persist()
        let refreshedAt = Date()
        lastMyHubRefreshAt = refreshedAt
        UserDefaults.standard.set(refreshedAt, forKey: "SoundHubMyHubLastRefreshAt")
    }

    func changeRemotePassword(currentPassword: String, newPassword: String) async throws {
        guard remoteUser != nil,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { throw SoundHubAPIError.invalidBaseURL }
        try await SoundHubRemoteActions(baseURL: url)
            .changePassword(currentPassword: currentPassword, newPassword: newPassword)
    }

    func resolveSoundCloudTrack(url trackURL: String) async throws -> SoundHubSoundCloudTrack {
        guard remoteUser != nil,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { throw SoundHubActionError.signInRequired }
        return try await SoundHubRemoteActions(baseURL: url).resolveSoundCloudTrack(url: trackURL)
    }

    func resolveSoundCloudPlaybackURL(trackURL: String) async throws -> URL {
        guard remoteUser != nil,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { throw SoundHubActionError.signInRequired }
        return try await SoundHubRemoteActions(baseURL: url).resolveSoundCloudPlaybackURL(trackURL: trackURL)
    }

    func shareURL(for song: Song) -> URL? {
        let identifierPattern = "^[A-Za-z0-9_-]+$"
        guard [song.rootID, song.id].allSatisfy({
            $0.range(of: identifierPattern, options: .regularExpression) != nil
        }) else { return nil }

        if let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
           let serviceURL = URL(string: value),
           serviceURL.scheme?.lowercased() == "https",
           serviceURL.host != nil,
           var components = URLComponents(url: serviceURL, resolvingAgainstBaseURL: false) {
            let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let route = "tree/\(song.rootID)&\(song.id)"
            components.path = basePath.isEmpty ? "/\(route)" : "/\(basePath)/\(route)"
            if let webURL = components.url { return webURL }
        }

        var components = URLComponents()
        components.scheme = "soundhub"
        components.host = "tree"
        components.path = "/\(song.rootID)&\(song.id)"
        return components.url
    }

    func signOut() {
        if remoteUser != nil,
           let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
           let url = URL(string: value) {
            Task { try? await SoundHubRemoteActions(baseURL: url).logout() }
        }
        remoteUser = nil
        isSignedIn = false
        restoreLocalState()
    }

    func toggleFavorite(_ songID: String) {
        let wasFavorite = favoriteIDs.contains(songID)
        let shouldAdd = !wasFavorite
        if shouldAdd { favoriteIDs.insert(songID) }
        else { favoriteIDs.remove(songID) }
        persist()
        guard remoteUser != nil,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        Task {
            do {
                let actions = SoundHubRemoteActions(baseURL: url)
                if shouldAdd { try await actions.addFavorite(songID: songID) }
                else { try await actions.removeFavorite(songID: songID) }
            } catch {
                if favoriteIDs.contains(songID) == shouldAdd {
                    if wasFavorite { favoriteIDs.insert(songID) }
                    else { favoriteIDs.remove(songID) }
                    persist()
                }
                profileMessage = "Favorite change did not reach SoundHub: \(error.localizedDescription)"
            }
        }
    }

    func vote(_ value: Int, for songID: String) {
        let oldValue = votes[songID] ?? 0
        // The legacy client toggles the active vote off when clicked again.
        let nextValue = oldValue == value ? 0 : value
        let likeDelta = nextValue - oldValue
        votes[songID] = nextValue
        guard let index = songs.firstIndex(where: { $0.id == songID }) else { return }
        var song = songs[index]
        song.likes = max(0, song.likes + nextValue - oldValue)
        songs[index] = song
        persist()
        guard remoteUser != nil,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        Task {
            do {
                try await SoundHubRemoteActions(baseURL: url).vote(songID: songID, value: nextValue)
            } catch {
                if votes[songID] == nextValue {
                    votes[songID] = oldValue
                    if let index = songs.firstIndex(where: { $0.id == songID }) {
                        songs[index].likes = max(0, songs[index].likes - likeDelta)
                    }
                }
                profileMessage = "Vote did not reach SoundHub: \(error.localizedDescription)"
            }
        }
    }

    func addSong(title: String, creator: String? = nil, genre: String, description: String, mediaURL: URL?, sourceURL: String? = nil, parent: Song?) async throws -> Song {
        let cleanCreator = creator?.trimmingCharacters(in: .whitespacesAndNewlines)
        if remoteUser != nil, let mediaURL {
            _ = try SoundHubRemoteActions.validateUploadFile(at: mediaURL, kind: .audio)
        }
        let savedMediaURL: URL?
        if let mediaURL {
            savedMediaURL = try await Task.detached(priority: .userInitiated) {
                try SoundHubLocalPersistence().copyAudioFile(from: mediaURL)
            }.value
        } else {
            savedMediaURL = nil
        }
        let remoteSong: SoundHubSong?
        if remoteUser != nil,
           let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
           let url = URL(string: value) {
            let uploadedAudioURL: String?
            if let savedMediaURL {
                uploadedAudioURL = try await SoundHubRemoteActions(baseURL: url)
                    .uploadMedia(fileURL: savedMediaURL, kind: .audio)
            } else {
                uploadedAudioURL = nil
            }
            remoteSong = try await SoundHubRemoteActions(baseURL: url).createSong(
                SoundHubRemoteSongInput(title: title,
                                        genre: genre.isEmpty ? nil : genre,
                                        description: description.isEmpty ? nil : description,
                                        url: uploadedAudioURL ?? sourceURL,
                                        rootId: parent?.rootID,
                                        parentId: parent?.id)
            )
        } else {
            remoteSong = nil
        }
        let id = remoteSong?.uuid ?? UUID().uuidString
        let remoteSourceURL = remoteSong?.url.flatMap { isSoundCloudPermalink($0) ? $0 : nil }
        let newSong = Song(
            id: id,
            title: title,
            creator: remoteSong?.authorName ?? cleanCreator.flatMap { $0.isEmpty ? nil : $0 } ?? displayName,
            genre: remoteSong?.genre ?? (genre.isEmpty ? "Uncategorized" : genre),
            branches: remoteSong?.forks ?? 0,
            likes: remoteSong?.like ?? 0,
            color: CatalogPalette.apiColors[songs.count % CatalogPalette.apiColors.count],
            parentID: remoteSong?.parentId ?? parent?.id,
            rootID: remoteSong?.rootId ?? parent?.rootID ?? id,
            description: description,
            mediaURL: remoteSourceURL == nil
                ? (remoteSong?.url.flatMap { URL(string: $0) } ?? savedMediaURL)
                : nil,
            isSample: false,
            sourceURL: sourceURL ?? remoteSourceURL
        )
        songs.append(newSong)
        createdSongIDs.insert(id)
        if remoteSong != nil {
            profileMessage = savedMediaURL == nil
                ? "Song added to SoundHub."
                : "Song and audio uploaded to SoundHub."
        } else {
            profileMessage = savedMediaURL == nil
                ? "Saved on this Mac. It has not been sent to the SoundHub server."
                : "Song and audio saved on this Mac. Server upload is not connected."
        }
        persist()
        return newSong
    }

    func recordBranch(from songID: String) async throws {
        guard !forkedSongIDs.contains(songID) else { return }
        let actionUserID = remoteUser?.id
        if actionUserID != nil {
            guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
                  let url = URL(string: value) else { throw SoundHubAPIError.invalidBaseURL }
            try await SoundHubRemoteActions(baseURL: url).recordBranch(from: songID)
        }
        if let actionUserID, remoteUser?.id != actionUserID { return }
        guard !forkedSongIDs.contains(songID) else { return }
        forkedSongIDs.insert(songID)
        if let index = songs.firstIndex(where: { $0.id == songID }) {
            songs[index].branches += 1
        }
        persist()
    }

    func saveProfile(name: String, imageURL: String? = nil, imageFileURL: URL? = nil,
                     details: SoundHubProfileDetails = .empty) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let cleanedDetails = SoundHubProfileDetails(
            email: details.email.trimmingCharacters(in: .whitespacesAndNewlines),
            bio: details.bio.trimmingCharacters(in: .whitespacesAndNewlines),
            location: details.location.trimmingCharacters(in: .whitespacesAndNewlines),
            website: details.website.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard cleanedDetails.email.count <= 254,
              cleanedDetails.email.isEmpty || cleanedDetails.email.range(
                of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression
              ) != nil,
              cleanedDetails.bio.count <= 500, cleanedDetails.location.count <= 120,
              cleanedDetails.website.count <= 2048 else {
            profileMessage = "Check the contact email and the length of your profile details."
            return
        }
        if !cleanedDetails.website.isEmpty {
            guard let website = URL(string: cleanedDetails.website),
                  website.scheme?.lowercased() == "https", website.host != nil,
                  website.user == nil, website.password == nil else {
                profileMessage = "Website must be a valid HTTPS address."
                return
            }
        }
        let cleanedImageURL = imageURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextImageURL: String?
        if let cleanedImageURL, !cleanedImageURL.isEmpty {
            guard let url = URL(string: cleanedImageURL),
                  url.scheme?.lowercased() == "https", url.host != nil else {
                profileMessage = "Profile image must use a valid HTTPS URL."
                return
            }
            nextImageURL = cleanedImageURL
        } else {
            nextImageURL = nil
        }

        if remoteUser != nil,
           let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
           let url = URL(string: value) {
            profileMessage = "Updating SoundHub profile…"
            Task {
                do {
                    let uploadedImageURL: String?
                    if let imageFileURL {
                        uploadedImageURL = try await SoundHubRemoteActions(baseURL: url)
                            .uploadMedia(fileURL: imageFileURL, kind: .profileImage)
                    } else {
                        uploadedImageURL = nil
                    }
                    let updated = try await SoundHubRemoteActions(baseURL: url)
                        .updateProfile(username: cleaned, profilePic: uploadedImageURL ?? nextImageURL)
                    remoteUser = updated
                    profileImageURL = updated.profilePic
                    displayName = updated.username
                    for index in songs.indices where createdSongIDs.contains(songs[index].id) {
                        songs[index].creator = updated.username
                    }
                    do {
                        profileDetails = try await SoundHubRemoteActions(baseURL: url)
                            .updateProfileDetails(cleanedDetails)
                        profileMessage = "SoundHub profile updated."
                    } catch {
                        profileMessage = "Name and image were saved, but profile details weren’t: \(error.localizedDescription)"
                    }
                    persist()
                } catch {
                    profileMessage = "Profile update did not reach SoundHub: \(error.localizedDescription)"
                }
            }
            return
        }

        if imageFileURL != nil {
            profileMessage = "Profile name is local. Sign in to upload a profile image."
        }

        profileImageURL = nextImageURL
        displayName = cleaned
        profileDetails = cleanedDetails
        for index in songs.indices where createdSongIDs.contains(songs[index].id) {
            songs[index].creator = cleaned
        }
        profileMessage = "Profile saved on this Mac."
        persist()
    }

    func connectToService() {
        let value = apiBaseURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), SoundHubRemoteActions.isAllowedServiceURL(url) else {
            serviceMessage = "Enter an HTTPS address without login details, query, or fragment. HTTP is allowed only for localhost development."
            return
        }

        let connectionID = UUID()
        serviceConnectionID = connectionID
        serviceMessage = "Checking SoundHub service readiness…"
        Task {
            do {
                try await SoundHubRemoteActions(baseURL: url).checkReadiness()
                guard connectionID == serviceConnectionID else { return }
                UserDefaults.standard.set(url.absoluteString, forKey: "SoundHubAPIBaseURL")
                loadRemoteCatalog(sort: serviceSort, from: url)
            } catch {
                guard connectionID == serviceConnectionID else { return }
                serviceMessage = "SoundHub could not connect: \(error.localizedDescription)"
            }
        }
    }

    func updateRemoteSort(_ sort: DiscoverySort) {
        let apiSort: SoundHubCatalogSort
        switch sort {
        case .newest: apiSort = .newest
        case .mostBranches: apiSort = .mostBranched
        case .mostLiked: apiSort = .mostLiked
        case .title: apiSort = .title
        }
        serviceSort = apiSort
        guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        loadRemoteCatalog(sort: apiSort, from: url)
    }

    func updateRemoteSearch(_ query: String) {
        catalogQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        loadRemoteCatalog(sort: serviceSort, from: url)
    }

    func loadMoreRemoteSongs() {
        guard !isLoadingService, !isLoadingMoreServiceSongs,
              let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value),
              loadedServicePages < (serviceSongCount + SoundHubSongPage.pageSize - 1) / SoundHubSongPage.pageSize else { return }
        isLoadingMoreServiceSongs = true
        let requestID = catalogRequestID
        let query = catalogQuery
        Task {
            do {
                let nextPage = loadedServicePages + 1
                let response = try await SoundHubRemoteActions(baseURL: url).songs(sort: serviceSort, page: nextPage, query: query)
                guard requestID == catalogRequestID else { return }
                let converted = convertRemoteSongs(response.songs)
                let knownIDs = Set(songs.map(\.id))
                songs.append(contentsOf: converted.filter { !knownIDs.contains($0.id) })
                loadedServicePages = nextPage
                serviceSongCount = response.number
                serviceMessage = "Loaded \(loadedServiceSongCount) of \(serviceSongCount) server songs."
                persist()
            } catch {
                guard requestID == catalogRequestID else { return }
                serviceMessage = "Couldn't load more songs: \(error.localizedDescription)"
            }
            if requestID == catalogRequestID { isLoadingMoreServiceSongs = false }
        }
    }

    private func loadRemoteCatalog(sort: SoundHubCatalogSort, from url: URL) {
        serviceSort = sort
        let requestID = UUID()
        catalogRequestID = requestID
        loadedServicePages = 0
        isLoadingService = true
        isLoadingMoreServiceSongs = false
        serviceMessage = "Connecting and loading the catalog…"
        let query = catalogQuery
        Task {
            do {
                let response = try await SoundHubRemoteActions(baseURL: url).songs(sort: sort, page: 1, query: query)
                guard requestID == catalogRequestID else { return }
                let localSongs = songs.filter { createdSongIDs.contains($0.id) }
                let converted = convertRemoteSongs(response.songs)
                let remoteIDs = Set(converted.map(\.id))
                songs = converted + localSongs.filter { !remoteIDs.contains($0.id) }
                loadedServicePages = 1
                serviceSongCount = response.number
                persist()
                serviceMessage = "Connected. Loaded \(converted.count) of \(serviceSongCount) server songs. Sign in to sync member actions."
            } catch {
                guard requestID == catalogRequestID else { return }
                serviceMessage = "Couldn't load the SoundHub catalog: \(error.localizedDescription)"
            }
            if requestID == catalogRequestID { isLoadingService = false }
        }
    }

    private func convertRemoteSongs(_ remoteSongs: [SoundHubSong]) -> [Song] {
        remoteSongs.enumerated().map { index, remote in
            let sourceURL = remote.url.flatMap { isSoundCloudPermalink($0) ? $0 : nil }
            return Song(id: remote.uuid, title: remote.title,
                        creator: remote.authorName ?? "SoundHub member",
                        genre: remote.genre ?? "Uncategorized", branches: remote.forks,
                        likes: remote.like, color: CatalogPalette.apiColors[index % CatalogPalette.apiColors.count],
                        parentID: remote.parentId, rootID: remote.rootId,
                        description: remote.description ?? "",
                        mediaURL: sourceURL == nil ? remote.url.flatMap { URL(string: $0) } : nil,
                        isSample: false, sourceURL: sourceURL)
        }
    }

    private func isSoundCloudPermalink(_ value: String) -> Bool {
        guard let host = URL(string: value)?.host?.lowercased() else { return false }
        return ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com"].contains(host)
    }

    func loadRemoteTree(rootID: String) {
        Task {
            do { try await refreshRemoteTree(rootID: rootID) }
            catch { serviceMessage = "Couldn't load this song tree: \(error.localizedDescription)" }
        }
    }

    func refreshRemoteTree(rootID: String) async throws {
        guard let value = UserDefaults.standard.string(forKey: "SoundHubAPIBaseURL"),
              let url = URL(string: value) else { return }
        let remoteTree = try await SoundHubRemoteActions(baseURL: url).tree(rootID: rootID)
        let localTreeSongs = songs.filter { createdSongIDs.contains($0.id) && $0.rootID == rootID }
        let converted = convertRemoteSongs(remoteTree)
        songs.removeAll { $0.rootID == rootID }
        songs.append(contentsOf: converted)
        let remoteIDs = Set(converted.map(\.id))
        songs.append(contentsOf: localTreeSongs.filter { !remoteIDs.contains($0.id) })
        persist()
    }

    func setServiceMessage(_ message: String) {
        serviceMessage = message
    }

    private func persist() {
        // Remote account data belongs to the SoundHub account and stays on the server.
        // Do not mix another member's private collections into the local catalog.
        guard remoteUser == nil else { return }
        do {
            try persistence.save(LocalSoundHubState(
                songs: songs,
                favoriteIDs: favoriteIDs,
                votes: votes,
                createdSongIDs: createdSongIDs,
                forkedSongIDs: forkedSongIDs,
                displayName: displayName,
                profileImageURL: profileImageURL,
                profileDetails: profileDetails
            ))
        } catch {
            profileMessage = "Couldn't save SoundHub data on this Mac: \(error.localizedDescription)"
        }
    }

    private func restoreLocalState() {
        profileMessage = nil
        if let state = persistence.load() {
            songs = state.songs.filter { !$0.isSample }
            favoriteIDs = state.favoriteIDs
            votes = state.votes
            createdSongIDs = state.createdSongIDs
            forkedSongIDs = state.forkedSongIDs
            displayName = state.displayName
            profileImageURL = state.profileImageURL
            profileDetails = state.profileDetails
        } else {
            songs = []
            favoriteIDs = []
            votes = [:]
            createdSongIDs = []
            forkedSongIDs = []
            displayName = ""
            profileImageURL = nil
            profileDetails = .empty
        }
    }
}

private enum SoundHubActionError: Error, LocalizedError {
    case signInRequired

    var errorDescription: String? {
        "Sign in to a SoundHub account to use this feature."
    }
}

private struct LocalSoundHubState {
    var songs: [Song]
    var favoriteIDs: Set<String>
    var votes: [String: Int]
    var createdSongIDs: Set<String>
    var forkedSongIDs: Set<String>
    var displayName: String
    var profileImageURL: String?
    var profileDetails: SoundHubProfileDetails
}

private struct StoredSoundHubState: Codable {
    var songs: [StoredSong]
    var favoriteIDs: [String]
    var votes: [String: Int]
    var createdSongIDs: [String]
    var forkedSongIDs: [String]
    var displayName: String
    var profileImageURL: String?
    var profileDetails: SoundHubProfileDetails?
}

private struct StoredSong: Codable {
    var id: String
    var title: String
    var creator: String
    var genre: String
    var branches: Int
    var likes: Int
    var red: Double
    var green: Double
    var blue: Double
    var parentID: String?
    var rootID: String
    var description: String
    var mediaURL: String?
    var isSample: Bool
    var sourceURL: String?

    init(_ song: Song) {
        id = song.id
        title = song.title
        creator = song.creator
        genre = song.genre
        branches = song.branches
        likes = song.likes
        let color = NSColor(song.color).usingColorSpace(.deviceRGB) ?? .white
        red = Double(color.redComponent)
        green = Double(color.greenComponent)
        blue = Double(color.blueComponent)
        parentID = song.parentID
        rootID = song.rootID
        description = song.description
        mediaURL = song.mediaURL?.absoluteString
        isSample = song.isSample
        sourceURL = song.sourceURL
    }

    var song: Song {
        Song(id: id, title: title, creator: creator, genre: genre, branches: branches,
             likes: likes, color: Color(red: red, green: green, blue: blue),
             parentID: parentID, rootID: rootID, description: description,
             mediaURL: mediaURL.flatMap { URL(string: $0) }, isSample: isSample,
             sourceURL: sourceURL)
    }
}

private struct SoundHubLocalPersistence {
    private var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("SoundHub", isDirectory: true)
            .appendingPathComponent("SoundHubStore.json")
    }

    func load() -> LocalSoundHubState? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(StoredSoundHubState.self, from: data) else { return nil }
        return LocalSoundHubState(songs: stored.songs.map(\.song),
                                  favoriteIDs: Set(stored.favoriteIDs), votes: stored.votes,
                                  createdSongIDs: Set(stored.createdSongIDs),
                                  forkedSongIDs: Set(stored.forkedSongIDs),
                                  displayName: stored.displayName,
                                  profileImageURL: stored.profileImageURL,
                                  profileDetails: stored.profileDetails ?? .empty)
    }

    func save(_ state: LocalSoundHubState) throws {
        guard let fileURL else { throw URLError(.fileDoesNotExist) }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let stored = StoredSoundHubState(songs: state.songs.map(StoredSong.init),
                                         favoriteIDs: state.favoriteIDs.sorted(), votes: state.votes,
                                         createdSongIDs: state.createdSongIDs.sorted(),
                                         forkedSongIDs: state.forkedSongIDs.sorted(),
                                         displayName: state.displayName,
                                         profileImageURL: state.profileImageURL,
                                         profileDetails: state.profileDetails)
        let data = try JSONEncoder().encode(stored)
        try data.write(to: fileURL, options: .atomic)
    }

    func copyAudioFile(from sourceURL: URL) throws -> URL {
        guard sourceURL.isFileURL,
              let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let audioDirectory = supportURL.appendingPathComponent("SoundHub/Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)

        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didStartAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension
        let destinationURL = audioDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext.isEmpty ? "audio" : ext)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }
}

private enum HubPage: String, CaseIterable, Identifiable {
    case discover = "Home"
    case tree = "Song Tree"
    case library = "MyHub"
    case create = "Create"
    case soundCloud = "SoundCloud"
    case profile = "Profile"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .discover: "house"
        case .tree: "point.3.connected.trianglepath.dotted"
        case .library: "square.stack"
        case .create: "square.and.arrow.up"
        case .soundCloud: "cloud"
        case .profile: "person.crop.circle"
        }
    }
}

private enum DiscoverySort: String, CaseIterable, Identifiable {
    case newest
    case mostBranches
    case mostLiked
    case title

    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Newest"
        case .mostBranches: "Most branched"
        case .mostLiked: "Hottest"
        case .title: "Title"
        }
    }
}

private enum SoundCloudTrackSort: String, CaseIterable, Identifiable {
    case newest
    case title
    case longest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Newest"
        case .title: "Title A–Z"
        case .longest: "Longest"
        }
    }
}

private enum SoundCloudLibrarySection: String, CaseIterable, Identifiable {
    case explore = "Explore"
    case uploads = "Uploads"
    case likes = "Likes"
    case recent = "Recently Played"
    case playlists = "Playlists"

    var id: String { rawValue }
}

private enum SoundCloudVisibilityFilter: String, CaseIterable, Identifiable {
    case all = "All visibility"
    case publicTracks = "Public"
    case privateTracks = "Private"

    var id: String { rawValue }
}

private enum SoundCloudDurationFilter: String, CaseIterable, Identifiable {
    case any = "Any length"
    case short = "Under 3 min"
    case medium = "3–10 min"
    case long = "Over 10 min"

    var id: String { rawValue }
}

private struct HubNavigationShortcut: ViewModifier {
    let key: KeyEquivalent?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(key, modifiers: .command)
        } else {
            content
        }
    }
}

private enum LibrarySection: String, CaseIterable, Identifiable {
    case myMusic = "My Music"
    case branches = "Branches"
    case favorites = "Favorites"
    case votes = "My Votes"
    var id: String { rawValue }
}

private struct TreeEntry: Identifiable {
    let song: Song
    let depth: Int
    var id: String { song.id }
}

private struct PositionedTreeEntry: Identifiable {
    let entry: TreeEntry
    let point: CGPoint
    var id: String { entry.id }
}

/// A native, pannable and zoomable lineage graph matching the legacy tree's main interaction.
private struct SongTreeGraph: View {
    let entries: [TreeEntry]
    let selectedSongID: String
    let onSelect: (Song) -> Void

    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @State private var basePan = CGSize.zero

    private var positionedEntries: [PositionedTreeEntry] {
        var depthRows: [Int: Int] = [:]
        return entries.map { entry in
            let row = depthRows[entry.depth, default: 0]
            depthRows[entry.depth] = row + 1
            return PositionedTreeEntry(
                entry: entry,
                point: CGPoint(x: 126 + CGFloat(entry.depth) * 238,
                               y: 76 + CGFloat(row) * 132)
            )
        }
    }

    private var graphSize: CGSize {
        let maxDepth = entries.map(\.depth).max() ?? 0
        let maxRows = Dictionary(grouping: entries, by: \.depth).values.map(\.count).max() ?? 1
        return CGSize(width: CGFloat(maxDepth + 1) * 238 + 160,
                      height: CGFloat(maxRows) * 132 + 80)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        let locations = Dictionary(uniqueKeysWithValues: positionedEntries.map { ($0.id, $0.point) })
                        for item in positionedEntries {
                            guard let parentID = item.entry.song.parentID,
                                  let parentPoint = locations[parentID] else { continue }
                            let start = CGPoint(x: parentPoint.x + 96, y: parentPoint.y)
                            let end = CGPoint(x: item.point.x - 96, y: item.point.y)
                            let middleX = (start.x + end.x) / 2
                            var path = Path()
                            path.move(to: start)
                            path.addCurve(to: end,
                                          control1: CGPoint(x: middleX, y: start.y),
                                          control2: CGPoint(x: middleX, y: end.y))
                            context.stroke(path, with: .color(.white.opacity(0.2)), lineWidth: 2)
                        }
                    }
                    .frame(width: graphSize.width, height: graphSize.height)

                    ForEach(positionedEntries) { item in
                        Button { onSelect(item.entry.song) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.entry.song.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Text("\(item.entry.song.creator) · \(item.entry.song.genre)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(SoundHubPalette.muted)
                                    .lineLimit(1)
                                HStack(spacing: 9) {
                                    Label("\(item.entry.song.likes)", systemImage: "hand.thumbsup")
                                    Label("\(item.entry.song.branches)", systemImage: "arrow.branch")
                                }
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(SoundHubPalette.muted)
                            }
                            .padding(11)
                            .frame(width: 192, height: 88, alignment: .leading)
                            .background(item.entry.song.id == selectedSongID ? SoundHubPalette.accent.opacity(0.22) : SoundHubPalette.panel,
                                        in: RoundedRectangle(cornerRadius: 11))
                            .overlay {
                                RoundedRectangle(cornerRadius: 11)
                                    .stroke(item.entry.song.id == selectedSongID ? SoundHubPalette.accent : Color.white.opacity(0.1), lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.entry.song.title), by \(item.entry.song.creator), depth \(item.entry.depth + 1)")
                        .position(item.point)
                    }
                }
                .frame(width: graphSize.width, height: graphSize.height, alignment: .topLeading)
                .scaleEffect(zoom, anchor: .topLeading)
                .offset(pan)
                .gesture(DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        pan = CGSize(width: basePan.width + value.translation.width,
                                     height: basePan.height + value.translation.height)
                    }
                    .onEnded { _ in basePan = pan })
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { value in zoom = min(max(baseZoom * value, 0.45), 2.2) }
                    .onEnded { _ in baseZoom = zoom })

                HStack(spacing: 7) {
                    Button { setZoom(zoom - 0.15) } label: { Image(systemName: "minus.magnifyingglass") }
                    Button("Reset") { zoom = 1; baseZoom = 1; pan = .zero; basePan = .zero }
                    Button { setZoom(zoom + 0.15) } label: { Image(systemName: "plus.magnifyingglass") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(9)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(8)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .overlay(alignment: .bottomLeading) {
            Text("Drag to pan · pinch or use the controls to zoom")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(SoundHubPalette.muted)
                .padding(9)
                .allowsHitTesting(false)
        }
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(max(value, 0.45), 2.2)
        baseZoom = zoom
    }
}

/// Accent colors for catalog cards.
private struct Song: Identifiable, Hashable {
    let id: String
    let title: String
    var creator: String
    let genre: String
    var branches: Int
    var likes: Int
    let color: Color
    let parentID: String?
    let rootID: String
    let description: String
    let mediaURL: URL?
    let isSample: Bool
    var sourceURL: String? = nil

    var canPlay: Bool { mediaURL != nil || (sourceURL.map(Self.isSoundCloudURL) ?? false) }

    static func isSoundCloudURL(_ value: String) -> Bool {
        guard let host = URL(string: value)?.host?.lowercased() else { return false }
        return ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com"].contains(host)
    }
}

private enum CatalogPalette {
    static let apiColors: [Color] = [
        Color(red: 0.40, green: 0.70, blue: 0.60),
        Color(red: 0.76, green: 0.52, blue: 0.34),
        Color(red: 0.48, green: 0.52, blue: 0.78),
        Color(red: 0.70, green: 0.42, blue: 0.57),
        Color(red: 0.77, green: 0.64, blue: 0.37),
        Color(red: 0.43, green: 0.68, blue: 0.72),
    ]
}

private struct SoundHubWindow: View {
    @EnvironmentObject private var model: SoundHubViewModel
    @EnvironmentObject private var soundCloudAccount: SoundCloudAccountModel
    @State private var page: HubPage = .discover
    @State private var selectedSongID = ""
    @State private var searchText = ""
    @FocusState private var searchFieldFocused: Bool
    @State private var searchTask: Task<Void, Never>?
    @State private var searchSuggestionSource: [String] = []
    @State private var discoverySort: DiscoverySort = DiscoverySort(
        rawValue: UserDefaults.standard.string(forKey: "SoundHubDiscoverySort") ?? ""
    ) ?? .mostLiked
    @State private var discoveryGenre = "All genres"
    @State private var recentlyViewedSongIDs = UserDefaults.standard.stringArray(forKey: "SoundHubRecentlyViewedSongIDs") ?? []
    @State private var librarySection: LibrarySection = .myMusic
    @State private var showingSignIn = false
    @State private var showingUploadSheet = false
    @State private var showingNewPlaylistSheet = false
    @State private var showingSoundCloudWelcome = false
    @State private var showingAutoLoginChoice = false
    @State private var soundCloudImportDraft: SoundHubImportDraft?
    @State private var branchParent: Song?
    @State private var profileName = ""
    @State private var profileEmail = ""
    @State private var profileBio = ""
    @State private var profileLocation = ""
    @State private var profileWebsite = ""
    @State private var profileImageText = ""
    @State private var showingProfilePreview = false
    @State private var profileSoundCloudClientID = UserDefaults.standard.string(forKey: "SoundCloudClientID") ?? ""
    @State private var profileSoundCloudSecret = ""
    @State private var selectedProfileImageURL: URL?
    @State private var showingProfileImagePicker = false
    @State private var libraryError: String?
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmNewPassword = ""
    @State private var passwordMessage: String?
    @State private var resolvingSoundCloudTrackIDs: Set<String> = []
    @State private var showingSoundCloudQueue = false
    @State private var showingNowPlaying = false
    @State private var showingQuickActions = false
    @AppStorage("SoundHubLegalAcceptedVersion") private var acceptedLegalVersion = ""
    @AppStorage("SoundHubLegalAcceptedAt") private var acceptedLegalAt = 0.0
    @AppStorage("SoundHubHasCompletedFirstRun") private var hasCompletedFirstRun = false
    @State private var legalAcknowledgmentChecked = false
    @State private var showingLegalDetails = false
    @State private var showingFirstRunWelcome = false
    @State private var didActivateAfterConsent = false
    @State private var legalReceiptMessage: String?
    @State private var soundCloudPlaybackError: String?
    @State private var previewStopTask: Task<Void, Never>?
    @State private var activePreviewToken: UUID?
    @State private var sleepTimerTask: Task<Void, Never>?
    @State private var sleepTimerRemainingSeconds: Int?
    @StateObject private var playback = SoundHubPlaybackModel()
    @StateObject private var soundCloudPlayback = SoundCloudPlaybackController()
    @StateObject private var soundCloudPlaylistStore = SoundCloudPlaylistStore()

    private var catalogSongs: [Song] { model.songs }

    private var searchSuggestions: [String] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        var seen = Set<String>()
        return searchSuggestionSource
            .filter { $0.localizedCaseInsensitiveContains(query) }
            .filter { seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .prefix(6)
            .map { $0 }
    }

    private func rebuildSearchSuggestionSource(from songs: [Song]) {
        searchSuggestionSource = songs
            .flatMap { [$0.title, $0.creator, $0.genre] }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var recentlyViewedSongs: [Song] {
        recentlyViewedSongIDs.compactMap { identifier in
            catalogSongs.first { $0.id == identifier }
        }
    }

    private func recordRecentlyViewed(_ song: Song) {
        recentlyViewedSongIDs.removeAll { $0 == song.id }
        recentlyViewedSongIDs.insert(song.id, at: 0)
        recentlyViewedSongIDs = Array(recentlyViewedSongIDs.prefix(8))
        UserDefaults.standard.set(recentlyViewedSongIDs, forKey: "SoundHubRecentlyViewedSongIDs")
    }

    private var selectedSong: Song {
        catalogSongs.first(where: { $0.id == selectedSongID }) ?? catalogSongs.first ?? Song(
            id: "", title: "No track selected", creator: "SoundHub", genre: "", branches: 0, likes: 0,
            color: SoundHubPalette.panel, parentID: nil, rootID: "", description: "", mediaURL: nil, isSample: false
        )
    }

    private var quickActions: [SoundHubQuickAction] {
        [
            SoundHubQuickAction(title: "Go to Home", subtitle: "Discover and browse tracks", symbol: "house", shortcut: "⌘1", isAvailable: true) { page = .discover },
            SoundHubQuickAction(title: "Open SoundCloud", subtitle: soundCloudAccount.isConnected ? "Uploads, likes, history, and playlists" : "Connect your SoundCloud account", symbol: "waveform", shortcut: "⌘2", isAvailable: true) {
                page = .soundCloud
                if !soundCloudAccount.isConnected { showingSoundCloudWelcome = true }
            },
            SoundHubQuickAction(title: "Open Song Tree", subtitle: "Browse connected songs and branches", symbol: "point.3.connected.trianglepath.dotted", shortcut: "⌘3", isAvailable: true) { page = .tree },
            SoundHubQuickAction(title: "Open MyHub", subtitle: "Your saved and created songs", symbol: "square.grid.2x2", shortcut: "⌘4", isAvailable: true) {
                page = .library
                if !model.isSignedIn { showingSignIn = true }
            },
            SoundHubQuickAction(title: "Create a SoundHub song", subtitle: "Start a song or branch", symbol: "plus.square", shortcut: "⌥⌘N", isAvailable: true) {
                page = .create
                if !model.isSignedIn { showingSignIn = true }
            },
            SoundHubQuickAction(title: "Open Profile & Settings", subtitle: "Manage SoundCloud setup and profile", symbol: "person.crop.circle", shortcut: "⌘6", isAvailable: true) { page = .profile },
            SoundHubQuickAction(title: "Find in SoundHub", subtitle: "Search songs, creators, and genres", symbol: "magnifyingglass", shortcut: "⌘F", isAvailable: true) { searchFieldFocused = true },
            SoundHubQuickAction(title: "New SoundCloud playlist", subtitle: "Create a personal playlist on this Mac", symbol: "music.note.list", shortcut: "⇧⌘N", isAvailable: soundCloudAccount.isConnected) {
                page = .soundCloud
                showingNewPlaylistSheet = true
            },
            SoundHubQuickAction(title: "Upload track to SoundCloud", subtitle: "Choose audio and optional cover art", symbol: "arrow.up.circle", shortcut: "⌘U", isAvailable: soundCloudAccount.isConnected) {
                page = .soundCloud
                showingUploadSheet = true
            },
            SoundHubQuickAction(title: soundCloudPlayback.currentTrack == nil ? "Play or pause selected song" : "Play or pause SoundCloud track", subtitle: "Control the current player", symbol: soundCloudPlayback.isPlaying ? "pause.fill" : "play.fill", shortcut: "⇧⌘P", isAvailable: soundCloudPlayback.currentTrack != nil || !selectedSong.id.isEmpty) {
                if soundCloudPlayback.currentTrack != nil { soundCloudPlayback.togglePlayPause() }
                else if !selectedSong.id.isEmpty { playback.toggle(song: selectedSong) }
            }
        ]
    }

    private func acceptLegalTerms() {
        guard legalAcknowledgmentChecked else { return }
        let acceptedAt = Date()
        self.acceptedLegalAt = acceptedAt.timeIntervalSince1970
        self.acceptedLegalVersion = SoundHubLegalTerms.version
        if let url = SoundHubLegalReceipt.write(
            acceptedAt: acceptedAt,
            version: SoundHubLegalTerms.version,
            userName: model.remoteUser?.username ?? model.displayName
        ) {
            legalReceiptMessage = "Consent receipt saved: \(url.lastPathComponent)"
        } else {
            legalReceiptMessage = "Consent was recorded on this Mac, but the PDF receipt could not be created. Use Export receipt in Profile."
        }
        activateAfterConsent()
        if !hasCompletedFirstRun { showingFirstRunWelcome = true }
    }

    private func exportLegalReceipt() {
        guard acceptedLegalAt > 0 else {
            legalReceiptMessage = "No consent receipt is recorded on this Mac yet."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "SoundHub Legal Notices.pdf"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        guard SoundHubLegalReceipt.write(
            to: destination,
            acceptedAt: Date(timeIntervalSince1970: acceptedLegalAt),
            version: acceptedLegalVersion,
            userName: model.remoteUser?.username ?? model.displayName
        ) != nil else {
            legalReceiptMessage = "Could not export the PDF receipt."
            return
        }
        legalReceiptMessage = "Consent receipt exported."
    }

    private func activateAfterConsent() {
        guard !didActivateAfterConsent else { return }
        didActivateAfterConsent = true
        model.startAfterLegalConsent()
        rebuildSearchSuggestionSource(from: catalogSongs)
        if soundCloudAccount.isConnected {
            Task { await soundCloudAccount.loadUploads() }
        }
        if soundCloudAccount.shouldAskAutoLogin {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if soundCloudAccount.shouldAskAutoLogin { showingAutoLoginChoice = true }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                VStack(spacing: 0) {
                    topBar
                    Group {
                        switch page {
                        case .discover: discover
                        case .tree: songTree
                        case .library:
                            if model.isSignedIn { library } else { signInRequired }
                        case .create:
                            if model.isSignedIn {
                                CreateSongView(parent: branchParent, importedTrack: soundCloudImportDraft) { song in
                                    selectSong(song)
                                    branchParent = nil
                                    soundCloudImportDraft = nil
                                    page = .tree
                                }
                            } else { signInRequired }
                        case .soundCloud:
                            SoundCloudLibraryView(searchText: searchText,
                                                  onManageCredentials: { page = .profile },
                                                  onPlayTrack: startSoundCloudTrack,
                                                  onImportTrack: beginSoundCloudImport,
                                                  canImportToSoundHub: model.hasConfiguredRemoteService,
                                                  onClearSearch: { searchText = "" },
                                                  resolvingTrackIDs: resolvingSoundCloudTrackIDs,
                                                  showingUploadSheet: $showingUploadSheet,
                                                  showingNewPlaylistSheet: $showingNewPlaylistSheet)
                        case .profile: profile
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(SoundHubPalette.background)
            }
            if soundCloudPlayback.currentTrack != nil {
                soundCloudPlayerBar
            } else if !selectedSong.id.isEmpty {
                playerBar
            }
        }
        .background(SoundHubPalette.background)
        .foregroundStyle(.white)
        .sheet(isPresented: $showingLegalDetails) {
            SoundHubLegalDetailsView()
                .frame(minWidth: 680, minHeight: 620)
        }
        .sheet(isPresented: $showingFirstRunWelcome) {
            SoundHubFirstRunWelcomeView(
                onExplore: {
                    hasCompletedFirstRun = true
                    showingFirstRunWelcome = false
                },
                onConnectSoundCloud: {
                    hasCompletedFirstRun = true
                    showingFirstRunWelcome = false
                    page = .soundCloud
                    showingSoundCloudWelcome = true
                }
            )
            .frame(width: 510, height: 420)
        }
        .overlay {
            if acceptedLegalVersion != SoundHubLegalTerms.version {
                SoundHubLegalConsentGate(
                    isChecked: $legalAcknowledgmentChecked,
                    onReview: { showingLegalDetails = true },
                    onDecline: { NSApp.terminate(nil) },
                    onAccept: acceptLegalTerms
                )
                .zIndex(20)
            }
        }
        .focusedSceneValue(\.soundHubSearchFocused, $searchFieldFocused)
        .focusedSceneValue(\.soundHubPlaybackActions, SoundHubPlaybackActions(
            toggle: {
                if soundCloudPlayback.currentTrack != nil {
                    soundCloudPlayback.togglePlayPause()
                } else if !selectedSong.id.isEmpty {
                    playback.toggle(song: selectedSong)
                }
            },
            previous: {
                if soundCloudPlayback.currentTrack != nil {
                    soundCloudPlayback.previous()
                } else {
                    moveSelection(by: -1)
                }
            },
            next: {
                if soundCloudPlayback.currentTrack != nil {
                    soundCloudPlayback.next()
                } else {
                    moveSelection(by: 1)
                }
            }
        ))
        .focusedSceneValue(\.soundHubMenuActions, SoundHubMenuActions(
            canCreateSong: model.hasConfiguredRemoteService,
            canUseSoundCloud: soundCloudAccount.isConnected,
            canDownloadSelectedAudio: !selectedSong.id.isEmpty && downloadableAudioURL(for: selectedSong) != nil,
            isSoundCloudConnected: soundCloudAccount.isConnected,
            createSong: {
                if model.isSignedIn { page = .create }
                else { showingSignIn = true }
            },
            newPlaylist: {
                page = .soundCloud
                showingNewPlaylistSheet = true
            },
            uploadTrack: {
                page = .soundCloud
                showingUploadSheet = true
            },
            refreshSoundCloud: {
                Task { await soundCloudAccount.loadUploads() }
            },
            downloadSelectedAudio: { downloadSongAudio(selectedSong) },
            openProfile: { page = .profile },
            openMyHub: {
                page = .library
                if model.remoteUser == nil { showingSignIn = true }
            },
            openSoundCloud: {
                page = .soundCloud
                if !soundCloudAccount.isConnected { showingSoundCloudWelcome = true }
            },
            connectSoundCloud: {
                page = .soundCloud
                showingSoundCloudWelcome = true
            },
            signOutSoundCloud: { Task { await soundCloudAccount.disconnect() } },
            showQuickActions: { showingQuickActions = true }
        ))
        .environmentObject(soundCloudPlayback)
        .environmentObject(soundCloudPlaylistStore)
        .overlay(alignment: .topTrailing) {
            if let soundCloudPlaybackError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(soundCloudPlaybackError).font(.system(size: 11))
                    Button { self.soundCloudPlaybackError = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(SoundHubPalette.muted)
                    }.buttonStyle(.plain).accessibilityLabel("Dismiss playback error")
                }
                .padding(12).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
                .padding(14).zIndex(2)
            }
        }
        .sheet(isPresented: $showingSignIn, onDismiss: {
            if model.isSignedIn, soundCloudImportDraft != nil { page = .create }
        }) {
            SoundHubSignInView()
                .environmentObject(model)
        }
        .sheet(isPresented: $showingNowPlaying) {
            SoundHubNowPlayingView(
                song: soundCloudPlayback.currentTrack == nil ? selectedSong : nil,
                soundCloudTrack: soundCloudPlayback.currentTrack,
                playback: playback,
                soundCloudPlayback: soundCloudPlayback,
                onPrevious: {
                    if soundCloudPlayback.currentTrack != nil { soundCloudPlayback.previous() }
                    else { moveSelection(by: -1) }
                },
                onNext: {
                    if soundCloudPlayback.currentTrack != nil { soundCloudPlayback.next() }
                    else { moveSelection(by: 1) }
                }
            )
            .frame(minWidth: 620, minHeight: 500)
        }
        .sheet(isPresented: $showingQuickActions) {
            SoundHubQuickActionsView(actions: quickActions)
                .frame(width: 520, height: 500)
        }
        .alert("Stay signed in on this Mac?", isPresented: $showingAutoLoginChoice) {
            Button("Not now", role: .cancel) { soundCloudAccount.setAutoLogin(false) }
            Button("Enable auto-login") { soundCloudAccount.setAutoLogin(true) }
        } message: {
            Text("Auto-login saves your SoundCloud session in Keychain so the app can reconnect when it opens. You can change this later in Profile.")
        }
        .onAppear {
            guard acceptedLegalVersion == SoundHubLegalTerms.version else { return }
            activateAfterConsent()
            if !hasCompletedFirstRun {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    if !hasCompletedFirstRun { showingFirstRunWelcome = true }
                }
            }
        }
        .onChange(of: soundCloudAccount.isConnected) { connected in
            if connected { showingSoundCloudWelcome = false }
        }
        .onChange(of: soundCloudAccount.needsSignIn) { needsSignIn in
            if needsSignIn {
                page = .soundCloud
                showingSoundCloudWelcome = true
            }
        }
        .onChange(of: soundCloudAccount.shouldAskAutoLogin) { shouldAsk in
            guard shouldAsk else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if soundCloudAccount.shouldAskAutoLogin { showingAutoLoginChoice = true }
            }
        }
        .onChange(of: model.songs) { songs in
            rebuildSearchSuggestionSource(from: songs)
            let songIDs = songs.map(\.id)
            if !songIDs.contains(selectedSongID), let firstID = songIDs.first {
                selectedSongID = firstID
            }
        }
        .onChange(of: searchText) { query in
            guard page == .discover else { return }
            searchTask?.cancel()
            searchTask = Task {
                do {
                    try await Task.sleep(nanoseconds: 300_000_000)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                model.updateRemoteSearch(query)
            }
        }
        .onChange(of: discoverySort) { sort in
            UserDefaults.standard.set(sort.rawValue, forKey: "SoundHubDiscoverySort")
        }
        .onOpenURL { url in
            openSharedTree(url)
        }
    }

    private func openSongTree(_ song: Song) {
        recordRecentlyViewed(song)
        selectSong(song)
        model.loadRemoteTree(rootID: song.rootID)
        page = .tree
    }

    private func openSharedTree(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let route: String
        if components.scheme?.lowercased() == "soundhub", components.host?.lowercased() == "tree" {
            route = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            let path = components.path
            guard path.hasPrefix("/tree/") else { return }
            route = String(path.dropFirst("/tree/".count))
        }
        let identifiers = route.split(separator: "&", omittingEmptySubsequences: false)
        guard identifiers.count == 2 else { return }
        let rootID = String(identifiers[0])
        let songID = String(identifiers[1])
        guard [rootID, songID].allSatisfy({
            !$0.isEmpty && $0.count <= 128 && $0.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
        }) else { return }

        Task {
            do {
                try await model.refreshRemoteTree(rootID: rootID)
                guard let song = model.songs.first(where: { $0.id == songID && $0.rootID == rootID }) else {
                    model.setServiceMessage("That shared song could not be found in this tree.")
                    return
                }
                selectSong(song)
                recordRecentlyViewed(song)
                page = .tree
            } catch {
                model.setServiceMessage("Couldn't open the shared song: \(error.localizedDescription)")
            }
        }
    }

    private func performMemberAction(_ action: () -> Void) {
        guard model.isSignedIn else {
            showingSignIn = true
            return
        }
        action()
    }

    private func beginBranch(from song: Song) {
        Task {
            do {
                try await model.recordBranch(from: song.id)
                branchParent = song
                page = .create
            } catch {
                libraryError = "Couldn't start this branch: \(error.localizedDescription)"
            }
        }
    }

    private func beginSoundCloudImport(_ track: SoundCloudLibraryTrack) {
        guard track.isPubliclyShareable else {
            soundCloudPlaybackError = track.sharing?.lowercased() == "private"
                ? "Private SoundCloud tracks can't be linked into a shared SoundHub song."
                : "SoundCloud didn't confirm this track is public, so it can't be imported into SoundHub."
            return
        }
        guard let permalink = track.permalinkURL, Song.isSoundCloudURL(permalink) else {
            soundCloudPlaybackError = "SoundCloud did not provide a public track link to import."
            return
        }
        guard model.hasConfiguredRemoteService else {
            soundCloudPlaybackError = "Connect to a SoundHub server in Profile before importing a SoundCloud track."
            return
        }

        soundCloudImportDraft = SoundHubImportDraft(
            sourceTitle: track.title,
            artist: track.artist ?? track.user?.username ?? "",
            genre: track.genre ?? "",
            description: track.trackDescription ?? "",
            permalink: permalink
        )
        branchParent = nil
        if model.isSignedIn {
            page = .create
        } else {
            showingSignIn = true
        }
    }

    private func selectSong(_ song: Song, autoplay: Bool = true) {
        let changed = selectedSongID != song.id
        if changed {
            cancelPreviewStop()
            soundCloudPlayback.stop(clearQueue: true)
            playback.stop()
        }
        selectedSongID = song.id
        if changed && autoplay && song.canPlay { playSong(song) }
    }

    private func previewSong(_ song: Song) {
        cancelPreviewStop()
        soundCloudPlayback.stop(clearQueue: true)
        playback.stop()
        selectSong(song, autoplay: false)
        playSong(song, isPreview: true)
    }

    private func playSong(_ song: Song, isPreview: Bool = false) {
        if !isPreview { cancelPreviewStop() }
        soundCloudPlayback.stop(clearQueue: true)
        if playback.currentSongID == song.id {
            playback.toggle(song: song)
            if isPreview, playback.isPlaying { beginPreviewStop(for: song) }
            return
        }
        if let mediaURL = song.mediaURL {
            playback.toggle(song: song, resolvedURL: mediaURL)
            if isPreview, playback.isPlaying { beginPreviewStop(for: song) }
            return
        }
        guard let sourceURL = song.sourceURL, Song.isSoundCloudURL(sourceURL) else {
            playback.setStatusMessage("No audio is attached to this song.")
            return
        }
        guard model.remoteUser != nil else {
            playback.setStatusMessage("Sign in to play SoundCloud tracks.")
            showingSignIn = true
            return
        }
        playback.setStatusMessage("Resolving SoundCloud stream…")
        Task {
            do {
                let url = try await model.resolveSoundCloudPlaybackURL(trackURL: sourceURL)
                guard selectedSongID == song.id else { return }
                playback.toggle(song: song, resolvedURL: url)
                if isPreview, playback.isPlaying { beginPreviewStop(for: song) }
            } catch {
                playback.setStatusMessage("SoundCloud playback unavailable: \(error.localizedDescription)")
            }
        }
    }

    private func startSoundCloudTrack(_ track: SoundCloudLibraryTrack, enqueue: Bool) {
        cancelPreviewStop()
        if !enqueue, soundCloudPlayback.currentTrack?.id == track.id {
            soundCloudPlayback.togglePlayPause()
            return
        }
        guard !resolvingSoundCloudTrackIDs.contains(track.id) else { return }
        resolvingSoundCloudTrackIDs.insert(track.id)
        Task {
            defer { resolvingSoundCloudTrackIDs.remove(track.id) }
            do {
                let streamURL = try await soundCloudAccount.playableURL(for: track)
                let sourceURL = track.permalinkURL.flatMap(URL.init(string:))
                guard let playable = SoundCloudPlayableTrack(
                    id: track.id,
                    title: track.title,
                    artist: track.artist ?? track.user?.username ?? soundCloudAccount.username ?? "SoundCloud",
                    artworkURL: track.artworkURL.flatMap(URL.init(string:)),
                    sourceURL: sourceURL,
                    playableURL: streamURL
                ) else {
                    throw NSError(domain: "SoundHub.SoundCloudPlayback", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "SoundCloud returned an invalid playback link."])
                }
                playback.stop()
                if enqueue {
                    soundCloudPlayback.append([playable])
                } else {
                    soundCloudPlayback.playQueue([playable], startingAt: 0)
                }
                soundCloudAccount.recordPlayedTrack(track)
            } catch {
                playback.setStatusMessage("SoundCloud playback unavailable: \(error.localizedDescription)")
                soundCloudPlaybackError = "Couldn't play \(track.title): \(error.localizedDescription)"
            }
        }
    }

    private func beginPreviewStop(for song: Song) {
        cancelPreviewStop()
        let token = UUID()
        activePreviewToken = token
        previewStopTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 30_000_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  activePreviewToken == token,
                  playback.currentSongID == song.id else { return }
            playback.stop()
            playback.setStatusMessage("30-second preview finished.")
            previewStopTask = nil
            activePreviewToken = nil
        }
    }

    private func cancelPreviewStop() {
        previewStopTask?.cancel()
        previewStopTask = nil
        activePreviewToken = nil
    }

    private func moveSelection(by offset: Int) {
        let songs = catalogSongs
        guard songs.count > 1,
              let index = songs.firstIndex(where: { $0.id == selectedSongID }) else { return }
        let nextIndex = (index + offset + songs.count) % songs.count
        selectSong(songs[nextIndex])
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image("SoundHubMark").resizable().scaledToFit().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SoundHub").font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("OPEN MUSIC").font(.system(size: 8, weight: .bold, design: .rounded)).tracking(1.5).foregroundStyle(SoundHubPalette.muted)
                }
            }
            .padding(.bottom, 32)

            Text("SOUNDCLOUD").font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(SoundHubPalette.muted).padding(.horizontal, 11).padding(.bottom, 8)
            navigationButton(.soundCloud)
            Text("LISTEN & EXPLORE").font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(SoundHubPalette.muted).padding(.horizontal, 11).padding(.top, 18).padding(.bottom, 8)
            navigationButton(.discover)
            navigationButton(.tree)
            Text("YOUR HUB").font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(SoundHubPalette.muted).padding(.horizontal, 11).padding(.top, 20).padding(.bottom, 8)
            navigationButton(.library)
            navigationButton(.create)
            navigationButton(.profile)

            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Label(soundCloudAccount.isConnected
                      ? (soundCloudAccount.username ?? "SoundCloud connected")
                      : "SoundCloud not connected",
                      systemImage: soundCloudAccount.isConnected ? "checkmark.circle.fill" : "cloud")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(SoundHubPalette.accent)
                Text(soundCloudAccount.isConnected
                     ? "\(soundCloudAccount.tracks.count) uploads loaded"
                     : "Connect to load your uploads.")
                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).fixedSize(horizontal: false, vertical: true)
                Button(soundCloudAccount.isConnected ? "Open uploads" : "Connect SoundCloud") {
                    page = .soundCloud
                    if !soundCloudAccount.isConnected { showingSoundCloudWelcome = true }
                }
                .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(SoundHubPalette.accent)
                if soundCloudAccount.isConnected {
                    Button("Sign out of SoundCloud") {
                        Task { await soundCloudAccount.disconnect() }
                    }
                    .buttonStyle(.plain).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(SoundHubPalette.muted)
                    .help("End this SoundCloud session on this Mac")
                }
            }
            .padding(12).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(20).frame(width: 225).background(SoundHubPalette.sidebar)
        .sheet(isPresented: $showingSoundCloudWelcome) {
            SoundCloudWelcomeSheet(onManageCredentials: { page = .profile })
                .environmentObject(soundCloudAccount)
        }
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(SoundHubPalette.muted)
                TextField(page == .soundCloud ? "Search SoundCloud tracks or your library" : "Search songs, creators, or genres", text: $searchText)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .focused($searchFieldFocused)
                    .accessibilityLabel("Search songs, creators, or genres")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(SoundHubPalette.muted)
                    }
                    .buttonStyle(.plain).help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: 350)
            .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .topLeading) {
                if searchFieldFocused && !searchSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Suggestions")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(SoundHubPalette.muted)
                            .padding(.horizontal, 9).padding(.top, 8).padding(.bottom, 3)
                        ForEach(searchSuggestions, id: \.self) { suggestion in
                            Button {
                                searchText = suggestion
                                searchFieldFocused = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
                                    Text(suggestion).font(.system(size: 11)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                        }
                    }
                    .padding(.bottom, 6)
                    .frame(width: 350, alignment: .leading)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.09), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
                    .offset(y: 42)
                    .zIndex(4)
                }
            }
            Button { showingQuickActions = true } label: {
                Label("Quick Actions", systemImage: "command")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(SoundHubPalette.muted)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Search pages and actions (⌘K)")
            .accessibilityLabel("Open Quick Actions")
            Spacer()
            Button {
                page = .soundCloud
                if !soundCloudAccount.isConnected { showingSoundCloudWelcome = true }
            } label: {
                Label(soundCloudAccount.isConnected ? (soundCloudAccount.username ?? "SoundCloud") : "Connect SoundCloud",
                      systemImage: soundCloudAccount.isConnected ? "checkmark.circle.fill" : "cloud")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(SoundHubPalette.accent)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 28).padding(.vertical, 17)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
    }

    private func navigationButton(_ item: HubPage) -> some View {
        Button { page = item } label: {
            HStack(spacing: 11) {
                Image(systemName: item.symbol).frame(width: 17)
                Text(item.rawValue)
                Spacer()
            }
            .font(.system(size: 13, weight: page == item ? .semibold : .regular))
            .foregroundStyle(page == item ? .white : SoundHubPalette.muted)
            .padding(.horizontal, 11).padding(.vertical, 9)
            .frame(minHeight: 38)
            .background(page == item ? Color.white.opacity(0.085) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .modifier(HubNavigationShortcut(key: navigationShortcut(for: item)))
        .help(navigationHelp(for: item))
        .accessibilityLabel(item.rawValue)
        .accessibilityValue(page == item ? "Current page" : "")
    }

    private func navigationShortcut(for item: HubPage) -> KeyEquivalent? {
        switch item {
        case .discover: KeyEquivalent("1")
        case .soundCloud: KeyEquivalent("2")
        case .tree: KeyEquivalent("3")
        case .library: KeyEquivalent("4")
        case .create: KeyEquivalent("5")
        case .profile: KeyEquivalent("6")
        }
    }

    private func navigationHelp(for item: HubPage) -> String {
        let labels: [HubPage: String] = [
            .discover: "⌘1", .soundCloud: "⌘2", .tree: "⌘3",
            .library: "⌘4", .create: "⌘5", .profile: "⌘6"
        ]
        guard let shortcut = labels[item] else { return item.rawValue }
        return "\(item.rawValue) (\(shortcut))"
    }

    private var discover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 13) {
                        Text("MUSIC GROWS\nWHEN IT'S SHARED")
                            .font(.system(size: 30, weight: .bold, design: .rounded)).tracking(-0.8)
                        Text("Explore open songs, follow the branches, and see where a shared idea can go.")
                            .font(.system(size: 13)).foregroundStyle(SoundHubPalette.muted).fixedSize(horizontal: false, vertical: true)
                        if !catalogSongs.isEmpty {
                            Button { openSongTree(selectedSong) } label: {
                                Label("Explore song tree", systemImage: "point.3.connected.trianglepath.dotted")
                                    .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 13).padding(.vertical, 9)
                                    .background(SoundHubPalette.accent, in: Capsule()).foregroundStyle(SoundHubPalette.background)
                            }.buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 0)
                    heroArtwork
                }
                .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [Color(red: 0.12, green: 0.23, blue: 0.20), SoundHubPalette.panel], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your SoundCloud uploads").font(.system(size: 16, weight: .semibold))
                            Text(soundCloudAccount.isConnected
                                 ? "\(soundCloudAccount.tracks.count) tracks in \(soundCloudAccount.username ?? "your account")"
                                 : "Connect SoundCloud to load your account library.")
                                .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                        }
                        Spacer()
                        Button(soundCloudAccount.isConnected ? "View all" : "Connect") {
                            page = .soundCloud
                            if !soundCloudAccount.isConnected { showingSoundCloudWelcome = true }
                        }.buttonStyle(.borderedProminent).controlSize(.small)
                    }
                    if soundCloudAccount.isBusy && soundCloudAccount.tracks.isEmpty {
                        ProgressView("Loading SoundCloud uploads…").font(.system(size: 11))
                    } else {
                        ForEach(soundCloudAccount.tracks.prefix(4)) { track in
                            HStack(spacing: 10) {
                                AsyncImage(url: track.artworkURL.flatMap(URL.init(string:))) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() }
                                    else { Image(systemName: "waveform").foregroundStyle(SoundHubPalette.accent) }
                                }
                                .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                    Text(track.genre ?? track.artist ?? track.user?.username ?? "SoundCloud upload")
                                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                                }
                                Spacer()
                                if let permalink = track.permalinkURL, let url = URL(string: permalink) {
                                    Link("Open", destination: url).font(.system(size: 10))
                                }
                            }
                            .padding(8).background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .padding(16).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))

                if !recentlyViewedSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 11) {
                        sectionHeader("Recently viewed", detail: "Pick up where you left off")
                        ForEach(recentlyViewedSongs) { song in
                            HStack(spacing: 8) {
                                Button { openSongTree(song) } label: { SongRow(song: song) }
                                    .buttonStyle(.plain)
                                Button {
                                    selectSong(song, autoplay: false)
                                    playSong(song)
                                } label: { Image(systemName: "play.fill") }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .help("Play \(song.title)")
                                    .accessibilityLabel("Play \(song.title)")
                                    .disabled(!song.canPlay)
                            }
                            .padding(8).background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    .padding(16)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))
                }

                if model.hasConfiguredRemoteService {
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("\(discoverySort.title) songs", detail: discoverySort == .mostLiked
                                      ? "Most upvoted by the community"
                                      : (discoverySort == .newest ? "Recently added to SoundHub" : "Explore the SoundHub catalog"))
                        HStack(spacing: 10) {
                            Label("Browse", systemImage: "slider.horizontal.3")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(SoundHubPalette.muted)
                            Picker("Filter by genre", selection: $discoveryGenre) {
                                ForEach(discoverGenres, id: \.self) { genre in
                                    Text(genre).tag(genre)
                                }
                            }
                            .pickerStyle(.menu)
                            .accessibilityLabel("Filter Discover by genre")
                            Spacer(minLength: 4)
                            Picker("Sort songs", selection: $discoverySort) {
                                ForEach(DiscoverySort.allCases) { sort in Text(sort.title).tag(sort) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .help("Sort songs by \(discoverySort.title.lowercased())")
                        }
                    }
                    .padding(14)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: discoverySort) { newSort in model.updateRemoteSort(newSort) }
                if discoverRoots.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "waveform").font(.system(size: 24)).foregroundStyle(SoundHubPalette.muted)
                        Text("No songs found").font(.system(size: 13, weight: .semibold))
                        Text(model.hasConfiguredRemoteService
                             ? (discoveryGenre == "All genres"
                                ? "The SoundHub catalog is empty or no songs match this search."
                                : "No \(discoveryGenre) songs match this search.")
                             : "Connect SoundCloud to browse your own uploads.")
                            .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                        if discoveryGenre != "All genres" {
                            Button("Show all genres") { discoveryGenre = "All genres" }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                        if !model.hasConfiguredRemoteService {
                            Button("Connect SoundCloud") { page = .soundCloud }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(28).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 13)], spacing: 13) {
                        ForEach(discoverRoots) { song in
                            SongCard(
                                song: song,
                                shareURL: model.shareURL(for: song),
                                isSelected: selectedSongID == song.id,
                                isFavorite: model.favoriteIDs.contains(song.id),
                                vote: model.votes[song.id] ?? 0,
                                action: { openSongTree(song) },
                                onPlay: { selectSong(song, autoplay: false); playSong(song) },
                                onPreview: { previewSong(song) },
                                onFavorite: { performMemberAction { model.toggleFavorite(song.id) } },
                                onVote: { value in performMemberAction { model.vote(value, for: song.id) } },
                                onBranch: { performMemberAction { beginBranch(from: song) } }
                            )
                        }
                    }
                }
                if model.hasMoreServiceSongs {
                    Button {
                        model.loadMoreRemoteSongs()
                    } label: {
                        HStack(spacing: 8) {
                            if model.isLoadingMoreServiceSongs { ProgressView().controlSize(.small) }
                            Text(model.isLoadingMoreServiceSongs ? "Loading…" : "Load more songs")
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isLoadingMoreServiceSongs)
                    .accessibilityHint("Loads the next page of SoundHub songs")
                }
                Text(model.remoteUser != nil
                     ? "SoundHub account connected. Member actions sync to SoundHub."
                     : (model.serviceSongCount > 0
                        ? "Showing \(model.loadedServiceSongCount) of \(model.serviceSongCount) server songs. Sign in to sync member actions."
                        : "Local catalog data · member actions save on this Mac"))
                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                }
            }
            .padding(28)
        }
    }

    private var songTree: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                pageHeading("Song tree", subtitle: "Follow how an original idea has been reworked and extended.")
                HStack(spacing: 14) {
                    artwork(for: selectedSong, size: 88)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ROOT SONG").font(.system(size: 9, weight: .bold)).tracking(1.4).foregroundStyle(SoundHubPalette.accent)
                        Text(rootSong(for: selectedSong).title).font(.system(size: 21, weight: .bold, design: .rounded))
                        Text("Started by \(rootSong(for: selectedSong).creator) · \(rootSong(for: selectedSong).genre)").font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                    }
                    Spacer()
                    Text("\(treeSize(for: selectedSong)) versions")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(SoundHubPalette.muted)
                        .padding(.horizontal, 11).padding(.vertical, 7).background(SoundHubPalette.panel, in: Capsule())
                }
                if !rootSong(for: selectedSong).description.isEmpty {
                    Text(rootSong(for: selectedSong).description)
                        .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let source = selectedSong.sourceURL, let sourceURL = URL(string: source) {
                    Link(destination: sourceURL) {
                        Label("Open SoundCloud source", systemImage: "arrow.up.right.square")
                    }
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(SoundHubPalette.accent)
                }
                SongTreeGraph(entries: treeRows(for: selectedSong),
                              selectedSongID: selectedSong.id,
                              onSelect: { song in selectSong(song) })
                    .frame(height: 430)
                Label(model.remoteUser == nil
                      ? "Select a version to play it, or use Create to add a branch saved on this Mac."
                      : "Select a version to play it, or use Create to add a branch to your SoundHub account.",
                      systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(13).frame(maxWidth: .infinity, alignment: .leading).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 10) {
                    Button { performMemberAction { model.toggleFavorite(selectedSong.id) } } label: {
                        Label(model.favoriteIDs.contains(selectedSong.id) ? "Favorited" : "Favorite", systemImage: model.favoriteIDs.contains(selectedSong.id) ? "star.fill" : "star")
                    }.buttonStyle(.bordered)
                    Button { performMemberAction { model.vote(1, for: selectedSong.id) } } label: {
                        Label("Upvote · \(selectedSong.likes)", systemImage: "hand.thumbsup")
                    }.buttonStyle(.bordered).tint(model.votes[selectedSong.id] == 1 ? SoundHubPalette.accent : nil)
                    Button { performMemberAction { model.vote(-1, for: selectedSong.id) } } label: {
                        Label("Downvote", systemImage: "hand.thumbsdown")
                    }.buttonStyle(.bordered).tint(model.votes[selectedSong.id] == -1 ? .red : nil)
                    Button { performMemberAction { beginBranch(from: selectedSong) } } label: {
                        Label("Create branch", systemImage: "arrow.branch")
                    }.buttonStyle(.borderedProminent)
                    if let shareURL = model.shareURL(for: selectedSong) {
                        ShareLink(item: shareURL) { Label("Share", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.bordered)
                    } else {
                        ShareLink(item: "SoundHub track: \(selectedSong.title) by \(selectedSong.creator)") {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }.buttonStyle(.bordered)
                    }
                    Spacer()
                }
            }.padding(28)
        }
    }

    private var library: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                pageHeading("Your library", subtitle: "Your songs and branches, together in one place.")
                HStack(spacing: 12) {
                    libraryStat("Songs", value: "\(model.createdSongIDs.count)")
                    libraryStat("Branches", value: "\(model.forkedSongIDs.count)")
                    libraryStat("Favorites", value: "\(model.favoriteIDs.count)")
                    libraryStat("Votes", value: "\(model.votes.values.filter { $0 != 0 }.count)")
                }
                Picker("Library section", selection: $librarySection) {
                    ForEach(LibrarySection.allCases) { section in Text(section.rawValue).tag(section) }
                }.pickerStyle(.segmented).frame(maxWidth: 470)
                if model.remoteUser != nil {
                    Button {
                        Task {
                            do { try await model.refreshRemoteMyHub() }
                            catch { libraryError = "MyHub refresh failed: \(error.localizedDescription)" }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if model.isSyncingMyHub { ProgressView().controlSize(.small) }
                            Text("Refresh from SoundHub")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isSyncingMyHub)
                    Group {
                        if let refreshedAt = model.lastMyHubRefreshAt {
                            HStack(spacing: 4) {
                                Text("Last synced")
                                Text(refreshedAt, style: .relative)
                            }
                            .help("Last successful refresh: \(refreshedAt.formatted(date: .abbreviated, time: .shortened))")
                        } else {
                            Text("Not synced yet")
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(SoundHubPalette.muted)
                }
                if let libraryError {
                    Text(libraryError).font(.system(size: 10)).foregroundStyle(.red)
                }
                sectionHeader(librarySection.rawValue, detail: model.remoteUser == nil ? "Saved on this Mac" : "Synced with SoundHub")
                ForEach(librarySongs) { song in
                    HStack(spacing: 8) {
                        Button { openSongTree(song) } label: { SongRow(song: song) }.buttonStyle(.plain)
                        if (librarySection == .myMusic || librarySection == .branches),
                           downloadableAudioURL(for: song) != nil {
                            Button {
                                downloadSongAudio(song)
                            } label: {
                                Image(systemName: "arrow.down.to.line")
                                    .frame(minWidth: 28, minHeight: 28)
                            }
                            .buttonStyle(.bordered)
                            .help("Download audio")
                            .accessibilityLabel("Download audio for \(song.title)")
                        }
                        if librarySection == .favorites {
                            Button { model.toggleFavorite(song.id) } label: { Image(systemName: "star.slash") }
                                .buttonStyle(.bordered).help("Remove from favorites")
                        }
                        if librarySection == .myMusic || librarySection == .branches {
                            Button { performMemberAction { beginBranch(from: song) } } label: {
                                Label("Create branch", systemImage: "arrow.branch")
                            }.buttonStyle(.bordered).help("Create a branch from this song")
                        }
                        if let shareURL = model.shareURL(for: song) {
                            ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up") }
                                .buttonStyle(.bordered).help("Share song")
                        }
                        if librarySection == .votes {
                            Label(model.votes[song.id] == 1 ? "Upvoted" : "Downvoted",
                                  systemImage: model.votes[song.id] == 1 ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(model.votes[song.id] == 1 ? SoundHubPalette.accent : .red)
                        }
                    }
                }
                if librarySongs.isEmpty {
                    Text(libraryEmptyMessage)
                        .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
                        .padding(20).frame(maxWidth: .infinity, alignment: .leading).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 12))
                }
            }.padding(28)
        }
    }

    private var profile: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                pageHeading("Profile", subtitle: "Manage your SoundCloud connection and SoundHub identity.")
                soundCloudProfileCard
                if model.remoteUser != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Change password").font(.system(size: 14, weight: .semibold))
                        SecureField("Current password", text: $currentPassword).textFieldStyle(.roundedBorder)
                        SecureField("New password (8–64 characters)", text: $newPassword).textFieldStyle(.roundedBorder)
                        SecureField("Confirm new password", text: $confirmNewPassword).textFieldStyle(.roundedBorder)
                        Button("Update password") {
                            guard newPassword.count >= 8, newPassword.count <= 64 else {
                                passwordMessage = "New password must be 8–64 characters."
                                return
                            }
                            guard newPassword == confirmNewPassword else {
                                passwordMessage = "New passwords do not match."
                                return
                            }
                            Task {
                                do {
                                    try await model.changeRemotePassword(currentPassword: currentPassword,
                                                                        newPassword: newPassword)
                                    passwordMessage = "Password updated on SoundHub."
                                    currentPassword = ""
                                    newPassword = ""
                                    confirmNewPassword = ""
                                } catch {
                                    passwordMessage = error.localizedDescription
                                }
                            }
                        }.buttonStyle(.bordered)
                        if let passwordMessage {
                            Text(passwordMessage).font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                        }
                    }
                    .padding(20).frame(maxWidth: 520, alignment: .leading)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))
                }
            }.padding(28)
        }
        .onAppear {
            profileName = model.displayName
            profileImageText = model.profileImageURL ?? ""
            profileEmail = model.profileDetails.email
            profileBio = model.profileDetails.bio
            profileLocation = model.profileDetails.location
            profileWebsite = model.profileDetails.website
            profileSoundCloudClientID = soundCloudAccount.clientID
        }
        .fileImporter(isPresented: $showingProfileImagePicker,
                      allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): selectedProfileImageURL = urls.first
            case .failure(let error): model.setServiceMessage("Couldn't select profile image: \(error.localizedDescription)")
            }
        }
    }

    private var soundCloudProfileCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                AsyncImage(url: profileAvatarURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .resizable().scaledToFit().foregroundStyle(SoundHubPalette.accent).padding(3)
                    }
                }
                .frame(width: 42, height: 42).clipShape(Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.isSignedIn ? model.displayName : (soundCloudAccount.username ?? "Your profile"))
                        .font(.system(size: 17, weight: .semibold))
                    Text(soundCloudAccount.isConnected
                         ? "SoundCloud · \(soundCloudAccount.username ?? "Connected")"
                         : (model.remoteUser == nil ? "SoundCloud not connected · SoundHub not signed in" : "SoundHub member · SoundCloud not connected"))
                        .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                }
                Spacer()
                Circle().fill(soundCloudAccount.isConnected ? SoundHubPalette.accent : .gray)
                    .frame(width: 8, height: 8)
                Text(soundCloudAccount.isConnected ? "Connected" : "Not connected")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(SoundHubPalette.muted)
            }
            Text("SoundCloud connection").font(.system(size: 13, weight: .semibold))
            Text("Client ID").font(.system(size: 11, weight: .semibold))
            TextField("Your SoundCloud Client ID", text: $profileSoundCloudClientID)
                .textFieldStyle(.roundedBorder)
            Text("Client Secret").font(.system(size: 11, weight: .semibold))
            SecureField(soundCloudAccount.hasSavedSecret ? "Saved in macOS Keychain · enter to replace" : "Your SoundCloud Client Secret",
                        text: $profileSoundCloudSecret)
                .textFieldStyle(.roundedBorder)
            Text("The secret is stored in macOS Keychain. Callback URL")
                .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
            HStack(spacing: 8) {
                Text(SoundCloudAccountModel.redirectURI)
                    .font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SoundCloudAccountModel.redirectURI, forType: .string)
                }.buttonStyle(.bordered).controlSize(.small)
            }
            Toggle("Auto-login on this Mac", isOn: Binding(
                get: { soundCloudAccount.isAutoLoginEnabled },
                set: { _ = soundCloudAccount.setAutoLogin($0) }
            )).disabled(!soundCloudAccount.isConnected)
            HStack(spacing: 9) {
                Button("Save SoundCloud credentials") {
                    guard soundCloudAccount.saveCredentials(clientID: profileSoundCloudClientID,
                                                            clientSecret: profileSoundCloudSecret.isEmpty ? "" : profileSoundCloudSecret) else { return }
                    profileSoundCloudSecret = ""
                }
                .buttonStyle(.bordered)
                .disabled(profileSoundCloudSecret.isEmpty && !soundCloudAccount.hasSavedSecret)
                if soundCloudAccount.isConnected {
                    Button("Open uploads") { page = .soundCloud }.buttonStyle(.borderedProminent)
                    Button("Sign out") { Task { await soundCloudAccount.disconnect() } }
                        .buttonStyle(.bordered).tint(.red)
                } else {
                    Button("Connect SoundCloud") {
                        if soundCloudAccount.saveCredentials(clientID: profileSoundCloudClientID,
                                                             clientSecret: profileSoundCloudSecret) {
                            profileSoundCloudSecret = ""
                            page = .soundCloud
                            Task { await soundCloudAccount.connect() }
                        }
                    }.buttonStyle(.borderedProminent)
                }
            }
            if let error = soundCloudAccount.errorMessage {
                Text(error).font(.system(size: 10)).foregroundStyle(.red)
            }
            Divider().overlay(Color.white.opacity(0.08))
            Text("SoundHub profile").font(.system(size: 13, weight: .semibold))
            Text("Display name").font(.system(size: 11, weight: .semibold))
            TextField("Your name", text: $profileName).textFieldStyle(.roundedBorder)
            Text("Contact email").font(.system(size: 11, weight: .semibold))
            TextField("you@example.com", text: $profileEmail)
                .textFieldStyle(.roundedBorder)
            Text("Artist bio · up to 500 characters").font(.system(size: 11, weight: .semibold))
            TextEditor(text: $profileBio)
                .font(.system(size: 11))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 88)
                .background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.08), lineWidth: 1))
            Text("Location").font(.system(size: 11, weight: .semibold))
            TextField("City or region", text: $profileLocation).textFieldStyle(.roundedBorder)
            Text("Website").font(.system(size: 11, weight: .semibold))
            TextField("https://…", text: $profileWebsite).textFieldStyle(.roundedBorder)
            Text("Profile image URL").font(.system(size: 11, weight: .semibold))
            TextField("https://…", text: $profileImageText).textFieldStyle(.roundedBorder)
            HStack {
                Button("Choose image") { showingProfileImagePicker = true }.buttonStyle(.bordered)
                if soundCloudAccount.avatarURL != nil {
                    Button("Use SoundCloud image") {
                        profileImageText = soundCloudAccount.avatarURL ?? ""
                        selectedProfileImageURL = nil
                    }.buttonStyle(.bordered)
                }
                Text(selectedProfileImageURL?.lastPathComponent ?? "")
                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
            }
            Button("Preview profile") {
                showingProfilePreview = true
            }.buttonStyle(.borderedProminent)
            if let message = model.profileMessage {
                Text(message).font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
            }
            Divider().overlay(Color.white.opacity(0.08))
            Text("Legal & privacy").font(.system(size: 13, weight: .semibold))
            Text("Terms version \(acceptedLegalVersion.isEmpty ? SoundHubLegalTerms.version : acceptedLegalVersion) · PDF: Documents/SoundHub Legal Notices.pdf")
                .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
            HStack {
                Button("Quick start") { showingFirstRunWelcome = true }
                    .buttonStyle(.bordered)
                Button("Review terms and privacy") { showingLegalDetails = true }
                    .buttonStyle(.bordered)
                Button("Export consent PDF") { exportLegalReceipt() }
                    .buttonStyle(.borderedProminent)
                    .disabled(acceptedLegalAt <= 0)
            }
            if let legalReceiptMessage {
                Text(legalReceiptMessage).font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
            }
        }
        .padding(20).frame(maxWidth: 620, alignment: .leading)
        .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))
        .sheet(isPresented: $showingProfilePreview) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Profile preview")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                HStack(spacing: 14) {
                    profilePreviewAvatar
                        .frame(width: 72, height: 72)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "Your name" : profileName.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.system(size: 18, weight: .semibold))
                            .lineLimit(2)
                        Text("SoundHub profile")
                            .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                    }
                }
                if !profileBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(profileBio.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if !profileLocation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(profileLocation, systemImage: "mappin.and.ellipse")
                    }
                    if !profileWebsite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       let website = URL(string: profileWebsite) {
                        Link("Website", destination: website)
                    }
                }
                .font(.system(size: 10)).foregroundStyle(SoundHubPalette.accent)
                Text("Contact email is saved with your profile and isn’t shown in this public preview.")
                    .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Back to edit") { showingProfilePreview = false }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Save profile") {
                        model.saveProfile(name: profileName, imageURL: profileImageText,
                                          imageFileURL: selectedProfileImageURL,
                                          details: SoundHubProfileDetails(email: profileEmail,
                                                                          bio: profileBio,
                                                                          location: profileLocation,
                                                                          website: profileWebsite))
                        showingProfilePreview = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24).frame(width: 410)
            .background(SoundHubPalette.background).foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private var profilePreviewAvatar: some View {
        if let selectedProfileImageURL,
           let image = previewImage(at: selectedProfileImageURL) {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            AsyncImage(url: profileAvatarURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable().scaledToFit().foregroundStyle(SoundHubPalette.accent).padding(4)
                }
            }
        }
    }

    private func previewImage(at url: URL) -> NSImage? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return NSImage(contentsOf: url)
    }

    private var profileAvatarURL: URL? {
        let draft = profileImageText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty, let url = URL(string: draft) { return url }
        if let soundCloudURL = soundCloudAccount.avatarURL.flatMap(URL.init(string:)) { return soundCloudURL }
        return model.profileImageURL.flatMap(URL.init(string:))
    }

    private var signInRequired: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageHeading("Sign in to MyHub", subtitle: "Access your music, branches, favorites, and profile.")
            Text(model.hasConfiguredRemoteService
                 ? "Sign in to your SoundHub account to sync your songs, branches, favorites, and votes."
                 : "SoundHub member accounts are unavailable here. Your SoundCloud account connects directly from the SoundCloud page.")
                .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if model.hasConfiguredRemoteService {
                    Button("Sign in to SoundHub") { showingSignIn = true }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("View SoundCloud uploads") { page = .soundCloud }
                        .buttonStyle(.borderedProminent)
                }
                Button("View SoundCloud uploads") { page = .soundCloud }
                    .buttonStyle(.bordered)
            }
        }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func downloadableAudioURL(for song: Song) -> URL? {
        guard let url = song.mediaURL else { return nil }
        if url.isFileURL { return url }
        guard url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    private func downloadSongAudio(_ song: Song) {
        guard let sourceURL = downloadableAudioURL(for: song) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = sourceURL.lastPathComponent.isEmpty
            ? "\(song.title).audio"
            : sourceURL.lastPathComponent
        panel.allowedContentTypes = [.audio]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        Task {
            do {
                if sourceURL.isFileURL {
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                } else {
                    let (temporaryURL, response) = try await URLSession.shared.download(from: sourceURL)
                    guard let httpResponse = response as? HTTPURLResponse,
                          (200..<300).contains(httpResponse.statusCode) else {
                        throw URLError(.badServerResponse)
                    }
                    try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
                }
                libraryError = "Downloaded audio for \(song.title)."
            } catch {
                libraryError = "Couldn't download audio for \(song.title): \(error.localizedDescription)"
            }
        }
    }

    private var librarySongs: [Song] {
        switch librarySection {
        case .myMusic: model.songs.filter { model.createdSongIDs.contains($0.id) }
        case .branches: model.songs.filter { model.forkedSongIDs.contains($0.id) }
        case .favorites: model.songs.filter { model.favoriteIDs.contains($0.id) }
        case .votes: model.songs.filter { (model.votes[$0.id] ?? 0) != 0 }
        }
    }

    private var libraryEmptyMessage: String {
        switch librarySection {
        case .myMusic: "Create a new song to see it in My Music."
        case .branches: "Create a branch from a song tree to see it here."
        case .favorites: "Favorite a song to save it here."
        case .votes: "Vote on a song to see it here."
        }
    }

    private var playerBar: some View {
        HStack(spacing: 8) {
            Button { showingNowPlaying = true } label: { artwork(for: selectedSong, size: 42) }
                .buttonStyle(.plain)
                .help("Open Now Playing")
                .accessibilityLabel("Open Now Playing for \(selectedSong.title)")
            Menu {
                Text(selectedSong.title)
                    .font(.headline)
                Text("by \(selectedSong.creator)")
                    .foregroundStyle(.secondary)
                if !selectedSong.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(selectedSong.description)
                        .lineLimit(4)
                        .foregroundStyle(.secondary)
                }
                Divider()
                Label(selectedSong.canPlay ? "Audio available" : "No audio attached",
                      systemImage: selectedSong.canPlay ? "waveform" : "waveform.slash")
                if playback.currentSongID == selectedSong.id && playback.duration > 0 {
                    Text("\(playback.timeString(playback.currentTime)) elapsed · \(playback.timeString(max(0, playback.duration - playback.currentTime))) remaining")
                        .foregroundStyle(.secondary)
                }
                Divider()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(selectedSong.title, forType: .string)
                } label: {
                    Label("Copy song title", systemImage: "doc.on.doc")
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedSong.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(selectedSong.creator)
                        .font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                }
                .frame(minWidth: 72, maxWidth: 150, alignment: .leading)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .help("Show song details and quick actions")
            .accessibilityLabel("Details for \(selectedSong.title)")
            Spacer(minLength: 2)
            HStack(spacing: 5) {
                Button { moveSelection(by: -1) } label: { Image(systemName: "backward.end.fill") }
                    .help("Select previous catalog song")
                    .accessibilityLabel("Previous song")
                    .frame(minWidth: 30, minHeight: 32)
                    .disabled(catalogSongs.count < 2)
                Button { playback.toggle(song: selectedSong) } label: {
                    Image(systemName: playback.currentSongID == selectedSong.id && playback.isPlaying ? "pause.fill" : "play.fill")
                }
                    .font(.system(size: 14)).help(selectedSong.canPlay ? "Play or pause this song" : "No playable audio is attached to this song")
                    .accessibilityLabel(playback.currentSongID == selectedSong.id && playback.isPlaying ? "Pause song" : "Play song")
                    .frame(minWidth: 32, minHeight: 32)
                    .disabled(!selectedSong.canPlay)
                Button { moveSelection(by: 1) } label: { Image(systemName: "forward.end.fill") }
                    .help("Select next catalog song")
                    .accessibilityLabel("Next song")
                    .frame(minWidth: 30, minHeight: 32)
                    .disabled(catalogSongs.count < 2)
            }.buttonStyle(.plain).foregroundStyle(SoundHubPalette.muted)
            Spacer(minLength: 2)
            if playback.duration > 0 {
                VStack(spacing: 3) {
                    Slider(value: Binding(get: { playback.currentTime }, set: { playback.seek(to: $0) }),
                           in: 0...max(playback.duration, 0.1))
                        .accessibilityLabel("Playback position")
                    HStack {
                        Text(playback.timeString(playback.currentTime))
                        Spacer()
                        Text(playback.timeString(playback.duration))
                    }
                    .font(.system(size: 9).monospacedDigit()).foregroundStyle(SoundHubPalette.muted)
                }
                .frame(minWidth: 100, maxWidth: 190)
            } else {
                Text(playback.statusMessage ?? (selectedSong.canPlay ? "Ready to play" : "No audio attached"))
                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                    .frame(minWidth: 80, maxWidth: 150, alignment: .trailing)
            }
            HStack(spacing: 6) {
                Image(systemName: playback.volume == 0 ? "speaker.slash" : "speaker.wave.2")
                    .foregroundStyle(SoundHubPalette.muted)
                Slider(value: Binding(get: { playback.volume }, set: { playback.setVolume($0) }), in: 0...1)
                    .frame(width: 58).accessibilityLabel("Playback volume")
            }
            sleepTimerMenu
        }
        .padding(.horizontal, 20).frame(height: 68)
        .background(SoundHubPalette.sidebar)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    private var soundCloudPlayerBar: some View {
        Group {
            if let track = soundCloudPlayback.currentTrack {
                HStack(spacing: 8) {
                    Button { showingNowPlaying = true } label: {
                        AsyncImage(url: track.artworkURL) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { Image(systemName: "waveform").foregroundStyle(SoundHubPalette.accent) }
                        }
                        .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Open Now Playing")
                    .accessibilityLabel("Open Now Playing for \(track.title)")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        Text(track.artist).font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                    }.frame(minWidth: 70, maxWidth: 140, alignment: .leading)
                    HStack(spacing: 4) {
                        Button { soundCloudPlayback.previous() } label: { Image(systemName: "backward.end.fill") }
                            .help("Previous track").accessibilityLabel("Previous SoundCloud track")
                        Button { soundCloudPlayback.togglePlayPause() } label: {
                            Image(systemName: soundCloudPlayback.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .font(.system(size: 14)).help("Play or pause")
                        .accessibilityLabel(soundCloudPlayback.isPlaying ? "Pause SoundCloud track" : "Play SoundCloud track")
                        Button { soundCloudPlayback.next() } label: { Image(systemName: "forward.end.fill") }
                            .help("Next track").accessibilityLabel("Next SoundCloud track")
                    }
                    .buttonStyle(.plain).foregroundStyle(SoundHubPalette.muted)
                    if soundCloudPlayback.canSeek {
                        VStack(spacing: 3) {
                            Slider(value: Binding(get: { soundCloudPlayback.currentTime },
                                                  set: { soundCloudPlayback.seek(to: $0) }),
                                   in: 0...max(soundCloudPlayback.duration, 0.1))
                                .accessibilityLabel("SoundCloud playback position")
                            HStack {
                                Text(playbackTime(soundCloudPlayback.currentTime))
                                Spacer()
                                Text(playbackTime(soundCloudPlayback.duration))
                            }.font(.system(size: 9).monospacedDigit()).foregroundStyle(SoundHubPalette.muted)
                        }
                        .frame(minWidth: 90, maxWidth: 220)
                    } else {
                        Text(soundCloudPlayback.statusMessage).font(.system(size: 10))
                            .foregroundStyle(SoundHubPalette.muted).lineLimit(1).frame(minWidth: 70, maxWidth: 150)
                    }
                    Menu {
                        Button(soundCloudPlayback.isShuffleEnabled ? "Turn shuffle off" : "Turn shuffle on") {
                            soundCloudPlayback.isShuffleEnabled.toggle()
                        }
                        Divider()
                        Button("Repeat off") { soundCloudPlayback.repeatMode = .off }
                        Button("Repeat track") { soundCloudPlayback.repeatMode = .one }
                        Button("Repeat queue") { soundCloudPlayback.repeatMode = .all }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: soundCloudPlayback.isShuffleEnabled ? "shuffle" : "ellipsis.circle")
                            if soundCloudPlayback.repeatMode != .off {
                                Image(systemName: soundCloudPlayback.repeatMode == .one ? "repeat.1" : "repeat")
                            }
                        }
                        .foregroundStyle(soundCloudPlayback.isShuffleEnabled || soundCloudPlayback.repeatMode != .off
                                         ? SoundHubPalette.accent : SoundHubPalette.muted)
                    }
                    .menuStyle(.borderlessButton)
                    .help("Playback options · repeat \(soundCloudPlayback.repeatMode.rawValue)")
                    .accessibilityLabel("Playback options")
                    sleepTimerMenu
                    Button { showingSoundCloudQueue.toggle() } label: {
                        Label("\(soundCloudPlayback.queue.count)", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    .buttonStyle(.plain).help("Show playback queue")
                    .popover(isPresented: $showingSoundCloudQueue) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Queue").font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Button("Clear upcoming") { soundCloudPlayback.clearUpcoming() }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            if soundCloudPlayback.isShuffleEnabled {
                                Label("Turn off shuffle to arrange upcoming tracks", systemImage: "shuffle")
                                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                            }
                            if soundCloudPlayback.queue.isEmpty {
                                Text("Your queue is empty.").font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 5) {
                                        ForEach(Array(soundCloudPlayback.queue.enumerated()), id: \.element.id) { entry in
                                            let isCurrent = entry.offset == soundCloudPlayback.currentIndex
                                            HStack(spacing: 7) {
                                                Button {
                                                    soundCloudPlayback.play(entry.element)
                                                } label: {
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        HStack(spacing: 5) {
                                                            if isCurrent {
                                                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(SoundHubPalette.accent)
                                                            }
                                                            Text(entry.element.title).font(.system(size: 11, weight: isCurrent ? .semibold : .regular)).lineLimit(1)
                                                        }
                                                        Text(entry.element.artist).font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                                                    }
                                                }.buttonStyle(.plain)
                                                Spacer(minLength: 4)
                                                if entry.offset > (soundCloudPlayback.currentIndex ?? -1) {
                                                    VStack(spacing: 0) {
                                                        Button {
                                                            soundCloudPlayback.moveUpcomingTrack(from: entry.offset, to: entry.offset - 1)
                                                        } label: {
                                                            Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold))
                                                        }
                                                        .disabled(soundCloudPlayback.isShuffleEnabled || entry.offset == (soundCloudPlayback.currentIndex ?? -1) + 1)
                                                        .accessibilityLabel("Move \(entry.element.title) earlier in queue")
                                                        Button {
                                                            soundCloudPlayback.moveUpcomingTrack(from: entry.offset, to: entry.offset + 1)
                                                        } label: {
                                                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                                                        }
                                                        .disabled(soundCloudPlayback.isShuffleEnabled || entry.offset == soundCloudPlayback.queue.count - 1)
                                                        .accessibilityLabel("Move \(entry.element.title) later in queue")
                                                    }
                                                    .buttonStyle(.plain).foregroundStyle(SoundHubPalette.muted)
                                                }
                                                Button { soundCloudPlayback.removeFromQueue(at: entry.offset) } label: {
                                                    Image(systemName: "xmark").foregroundStyle(SoundHubPalette.muted)
                                                }.buttonStyle(.plain).accessibilityLabel("Remove \(entry.element.title) from queue")
                                            }
                                            .padding(7)
                                            .background(isCurrent ? SoundHubPalette.raised : SoundHubPalette.background,
                                                        in: RoundedRectangle(cornerRadius: 7))
                                            .draggable(entry.element.id)
                                            .dropDestination(for: String.self) { draggedIDs, _ in
                                                guard !soundCloudPlayback.isShuffleEnabled,
                                                      let draggedID = draggedIDs.first,
                                                      let source = soundCloudPlayback.queue.firstIndex(where: { $0.id == draggedID }) else {
                                                    return false
                                                }
                                                soundCloudPlayback.moveUpcomingTrack(from: source, to: entry.offset)
                                                return source != entry.offset
                                            }
                                        }
                                    }
                                }
                                .frame(maxHeight: 320)
                            }
                        }
                        .padding(14).frame(width: 320, alignment: .leading)
                        .background(SoundHubPalette.panel)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14).frame(height: 68)
                .background(SoundHubPalette.sidebar)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
            }
        }
    }

    private func playbackTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var sleepTimerMenu: some View {
        Menu {
            Button("15 minutes") { startSleepTimer(minutes: 15) }
            Button("30 minutes") { startSleepTimer(minutes: 30) }
            Button("60 minutes") { startSleepTimer(minutes: 60) }
            if sleepTimerTask != nil {
                Divider()
                Button("Cancel sleep timer", role: .destructive) { cancelSleepTimer() }
            }
        } label: {
            Image(systemName: sleepTimerTask == nil ? "moon.zzz" : "moon.zzz.fill")
                .foregroundStyle(sleepTimerTask == nil ? SoundHubPalette.muted : SoundHubPalette.accent)
        }
        .menuStyle(.borderlessButton)
        .help(sleepTimerRemainingSeconds.map { "Pause playback in \(max(1, ($0 + 59) / 60)) minutes" } ?? "Set a sleep timer")
        .accessibilityLabel(sleepTimerRemainingSeconds.map { "Sleep timer, \(max(1, ($0 + 59) / 60)) minutes remaining" } ?? "Set sleep timer")
    }

    private func startSleepTimer(minutes: Int) {
        cancelSleepTimer()
        sleepTimerRemainingSeconds = minutes * 60
        sleepTimerTask = Task { @MainActor in
            for _ in 0..<minutes {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled else { return }
                sleepTimerRemainingSeconds = max(0, (sleepTimerRemainingSeconds ?? 60) - 60)
            }
            guard !Task.isCancelled else { return }
            soundCloudPlayback.pause()
            if playback.isPlaying, playback.currentSongID == selectedSong.id {
                playback.toggle(song: selectedSong)
            }
            sleepTimerTask = nil
            sleepTimerRemainingSeconds = nil
        }
    }

    private func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerRemainingSeconds = nil
    }

    private var heroArtwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18).fill(LinearGradient(colors: [SoundHubPalette.accent.opacity(0.7), Color(red: 0.14, green: 0.38, blue: 0.32), Color(red: 0.25, green: 0.18, blue: 0.30)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "waveform.path").font(.system(size: 56, weight: .light)).foregroundStyle(.white.opacity(0.88))
            Circle().stroke(.white.opacity(0.18), lineWidth: 1).frame(width: 128, height: 128)
            Circle().stroke(.white.opacity(0.12), lineWidth: 1).frame(width: 160, height: 160)
        }.frame(width: 190, height: 150)
    }

    private var filteredSongs: [Song] {
        guard !searchText.isEmpty else { return catalogSongs }
        return catalogSongs.filter { "\($0.title) \($0.creator) \($0.genre)".localizedCaseInsensitiveContains(searchText) }
    }

    private var discoverGenres: [String] {
        let genres = Set(catalogSongs.map { $0.genre.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
        return ["All genres"] + genres.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var discoverRoots: [Song] {
        let genreMatches = filteredSongs.filter { song in
            discoveryGenre == "All genres" || song.genre.localizedCaseInsensitiveCompare(discoveryGenre) == .orderedSame
        }
        // Search responses are paged matching tracks, including branches; show each hit
        // directly so a match remains visible even when its root is on another page.
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return genreMatches
        }
        let matchingRoots = Set(genreMatches.map(\.rootID))
        let roots = catalogSongs.filter {
            $0.parentID == nil && matchingRoots.contains($0.rootID) &&
            (discoveryGenre == "All genres" || $0.genre.localizedCaseInsensitiveCompare(discoveryGenre) == .orderedSame)
        }
        // The service already applies the selected sort across the full result set.
        if model.loadedServicePages > 0 { return roots }
        let positions = Dictionary(uniqueKeysWithValues: catalogSongs.enumerated().map { ($0.element.id, $0.offset) })
        return roots.sorted {
            switch discoverySort {
            case .newest:
                return positions[$0.id, default: 0] > positions[$1.id, default: 0]
            case .mostBranches:
                if $0.branches != $1.branches { return $0.branches > $1.branches }
            case .mostLiked:
                if $0.likes != $1.likes { return $0.likes > $1.likes }
            case .title:
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    private func sectionHeader(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 18, weight: .bold, design: .rounded))
            Spacer()
            Text(detail).font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
        }
    }

    private func pageHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 27, weight: .bold, design: .rounded))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
        }
    }

    private func artwork(for song: Song, size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: max(7, size * 0.19)).fill(LinearGradient(colors: [song.color, song.color.opacity(0.42)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "waveform").font(.system(size: size * 0.35, weight: .medium)).foregroundStyle(.white.opacity(0.85))
        }.frame(width: size, height: size)
    }

    private func rootSong(for song: Song) -> Song {
        let indexed = Dictionary(uniqueKeysWithValues: catalogSongs.map { ($0.id, $0) })
        var current = song
        var visited = Set<String>()
        while let parentID = current.parentID,
              visited.insert(current.id).inserted,
              let parent = indexed[parentID] {
            current = parent
        }
        return current
    }

    private func treeRows(for song: Song) -> [TreeEntry] {
        let root = rootSong(for: song)
        let source = catalogSongs.filter { $0.rootID == root.rootID }
        let indexed = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0) })
        var result: [TreeEntry] = []
        var visited = Set<String>()
        func append(_ node: Song, depth: Int) {
            guard visited.insert(node.id).inserted else { return }
            result.append(TreeEntry(song: node, depth: depth))
            source.filter { $0.parentID == node.id }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                .forEach { append($0, depth: depth + 1) }
        }
        if let actualRoot = indexed[root.id] { append(actualRoot, depth: 0) }
        for orphan in source where !visited.contains(orphan.id) { append(orphan, depth: 0) }
        return result
    }

    private func treeSize(for song: Song) -> Int { treeRows(for: song).count }

    private func libraryStat(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1.1).foregroundStyle(SoundHubPalette.muted)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded))
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct CreateSongView: View {
    @EnvironmentObject private var model: SoundHubViewModel
    @State private var title: String
    @State private var creator: String
    @State private var genre: String
    @State private var description: String
    @State private var selectedAudioURL: URL?
    @State private var showingFilePicker = false
    @State private var isSavingSong = false
    @State private var saveError: String?

    private var titleValidationMessage: String? {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.count < 3 { return "Use at least 3 characters." }
        if value.count > 15 { return "Keep the title to 15 characters or fewer." }
        if value.range(of: "^[A-Za-z0-9 ]+$", options: .regularExpression) == nil {
            return "Use letters, numbers, and spaces only."
        }
        return nil
    }

    private var canCreateSong: Bool {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return (3...15).contains(value.count) && value.range(of: "^[A-Za-z0-9 ]+$", options: .regularExpression) != nil
    }

    private var descriptionForSave: String {
        guard let importedTrack else { return description }
        var sections = ["Original SoundCloud title: \(importedTrack.sourceTitle)"]
        let sourceArtist = creator.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sourceArtist.isEmpty { sections.append("Artist: \(sourceArtist)") }
        let listenerDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !listenerDescription.isEmpty { sections.append(listenerDescription) }
        return String(sections.joined(separator: "\n\n").prefix(2000))
    }

    let parent: Song?
    let importedTrack: SoundHubImportDraft?
    let onCreated: (Song) -> Void

    init(parent: Song?, importedTrack: SoundHubImportDraft? = nil, onCreated: @escaping (Song) -> Void) {
        self.parent = parent
        self.importedTrack = importedTrack
        self.onCreated = onCreated
        _title = State(initialValue: Self.suggestedTitle(importedTrack?.sourceTitle))
        _creator = State(initialValue: importedTrack?.artist ?? "")
        _genre = State(initialValue: importedTrack?.genre ?? "")
        _description = State(initialValue: importedTrack?.description ?? "")
    }

    private static func suggestedTitle(_ sourceTitle: String?) -> String {
        guard let sourceTitle else { return "" }
        let compatible = sourceTitle.unicodeScalars.filter {
            let scalar = $0.value
            return (65...90).contains(scalar) || (97...122).contains(scalar) ||
                (48...57).contains(scalar) || scalar == 32
        }
        let cleaned = String(String.UnicodeScalarView(compatible))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let suggestion = String(cleaned.prefix(15)).trimmingCharacters(in: .whitespaces)
        return suggestion.count >= 3 ? suggestion : "SoundCloud Song"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                pageHeading
                if let parent {
                    Label("Branching from: \(parent.title)", systemImage: "arrow.branch")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(SoundHubPalette.accent)
                }
                if let importedTrack {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Importing from SoundCloud", systemImage: "arrow.down.doc")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(SoundHubPalette.accent)
                        Text("Source title: \(importedTrack.sourceTitle)")
                            .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                            .textSelection(.enabled)
                        Text("The SoundHub title must use 3–15 letters, numbers, or spaces. Review the suggested title before saving.")
                            .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                        Link("Open source on SoundCloud", destination: URL(string: importedTrack.permalink)!)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .padding(12).frame(maxWidth: 610, alignment: .leading)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 15) {
                    labeledField("Song title", placeholder: "Give your idea a name") {
                        TextField("Give your idea a name", text: $title)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: title) { newValue in
                                if newValue.count > 15 { title = String(newValue.prefix(15)) }
                            }
                    }
                    if let titleValidationMessage {
                        Text(titleValidationMessage).font(.system(size: 10)).foregroundStyle(.orange)
                    } else if !title.isEmpty {
                        Label("Title looks good", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 10)).foregroundStyle(SoundHubPalette.accent)
                    }
                    if importedTrack != nil {
                        labeledField("Source artist", placeholder: "Artist name") {
                            TextField("Artist name", text: $creator).textFieldStyle(.roundedBorder)
                        }
                    }
                    labeledField("Genre", placeholder: "Ambient, indie, electronic…") {
                        TextField("Ambient, indie, electronic…", text: $genre).textFieldStyle(.roundedBorder)
                    }
                    labeledField("Description", placeholder: "What should listeners know?") {
                        TextEditor(text: $description).frame(minHeight: 90).padding(5)
                            .background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 8))
                    }
                    HStack {
                        Button { showingFilePicker = true } label: {
                            Label(selectedAudioURL == nil ? "Choose audio file" : "Change audio file", systemImage: "waveform.badge.plus")
                        }.buttonStyle(.bordered)
                        Text(selectedAudioURL?.lastPathComponent ?? "No audio selected")
                            .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                    }
                    Label(model.remoteUser == nil
                          ? "A signed-in SoundHub account is required to upload audio."
                          : "Audio upload requires configured SoundHub media storage.",
                          systemImage: "info.circle")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                    if let saveError {
                        Text(saveError).font(.system(size: 10)).foregroundStyle(.red)
                    }
                    Button {
                        guard canCreateSong, !isSavingSong else { return }
                        isSavingSong = true
                        saveError = nil
                        Task {
                            do {
                                let created = try await model.addSong(
                                    title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                    creator: creator,
                                    genre: genre, description: descriptionForSave,
                                    mediaURL: selectedAudioURL,
                                    sourceURL: importedTrack?.permalink,
                                    parent: parent
                                )
                                onCreated(created)
                            } catch {
                                saveError = "Couldn't save the song or audio: \(error.localizedDescription)"
                            }
                            isSavingSong = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isSavingSong { ProgressView().controlSize(.small) }
                            Label(isSavingSong ? "Saving…" : (parent == nil ? "Create song" : "Create branch"),
                                  systemImage: parent == nil ? "plus" : "arrow.branch")
                        }
                    }
                    .buttonStyle(.borderedProminent).disabled(!canCreateSong || isSavingSong)
                }
                .padding(20).frame(maxWidth: 610, alignment: .leading).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))
            }.padding(28)
        }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            selectedAudioURL = url
        }
    }

    private var pageHeading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(parent == nil ? "Create" : "Create a branch")
                .font(.system(size: 27, weight: .bold, design: .rounded))
            Text(parent == nil ? "Start a new song tree with an original idea." : "Add your own version to this song tree.")
                .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
        }
    }

    private func labeledField<Field: View>(_ title: String, placeholder: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold))
            field()
        }
    }
}

private enum SoundHubLegalTerms {
    static let version = "2026-12-28.2"
    static let legalCenter = URL(string: "https://soundhub-by-black-lion-studios.web.app/legal.html")!

    static let sections: [(String, String)] = [
        ("Who publishes SoundHub", "SoundHub is developed by Black Lion Studios, a subsidiary of Solid Art Entertainment, LLC. Solid Art Entertainment, LLC is the identified parent company and publisher. The company’s business mailing address, formation jurisdiction, governing law, and monitored legal/privacy/copyright contacts still need to be published and verified. Those details remain part of the continuing legal refinement."),
        ("Eligibility and accounts", "Use the service only if you can legally agree to these terms where you live. Do not use it if you are under 13. If you are a minor under the age of majority where you live, get a parent or guardian’s permission and supervision. Keep account credentials private, provide accurate account information, and tell the operator through its verified private support channel if you believe an account has been accessed without permission."),
        ("Permission to use the software", "Solid Art Entertainment, LLC grants you a limited, non-exclusive, non-transferable permission to install and use an authorized SoundHub copy for lawful personal or business music-artist workflows, at no charge under the current release. Do not resell, sublicense, or redistribute the app or its installer without written permission. This permission does not cover third-party software, SoundCloud content, or music rights; their licenses and terms remain separate. Mandatory legal rights are not waived."),
        ("What the app does", "SoundHub provides a desktop music discovery, playback, catalog, profile, branching, and SoundCloud-connected experience. Features depend on your app version, configured SoundHub service, network, operating system, and third-party availability. SoundHub does not promise uninterrupted access, permanent storage, audience, earnings, or particular performance."),
        ("Your music and other uploads", "You keep rights you hold in your music, recordings, artwork, writing, and profile material. You are responsible for clearing every right needed for the uses you request, including rights in both the musical composition and the sound recording, samples, performances, artwork, and collaborators’ contributions. Upload only material you own or are authorized to use. Do not upload infringing, unlawful, deceptive, abusive, privacy-invasive, or malware-containing material."),
        ("Limited license needed to run SoundHub", "When you submit content to a SoundHub service, you give the operator a non-exclusive, worldwide, royalty-free license to host, store, reproduce, process, transmit, display, and make the technical copies needed to provide, secure, and maintain the SoundHub features you request. This license ends when the content is deleted from active service, except for copies retained in backups or records where technically necessary or legally required. This does not transfer ownership or authorize unrelated commercial use of your work."),
        ("Branches, sharing, and public information", "Song branches and shared catalog items may expose the metadata and audio URL you submit to other SoundHub users. Do not place private, confidential, or personal information in a public title, description, profile, or upload. A profile contact email is stored as account metadata and is not shown in the app’s profile preview. The website privacy notice describes the current known data practices and outstanding items that the publisher must confirm."),
        ("SoundCloud and other providers", "SoundHub is independent and is not sponsored, affiliated with, or endorsed by SoundCloud. When you connect an account or request a SoundCloud feature, SoundCloud receives the requests and data needed to perform that action and its own terms and privacy notice apply. Do not bypass provider access controls, permissions, rate limits, or creator settings. You are responsible for reviewing provider terms and for content hosted by third parties."),
        ("Copyright notices and DMCA process", "A DMCA notice, when applicable, should identify the copyrighted work; identify the allegedly infringing SoundHub material and its location; give the claimant’s name and contact details; include a good-faith belief statement; include the required accuracy and authority statements under penalty of perjury; and be signed physically or electronically. A counter-notice should identify the removed material and prior location, include the required good-faith mistake or misidentification statement, provide the subscriber’s name, address, and phone number, include consent to the relevant federal court jurisdiction and acceptance of service, and be signed. A compliant counter-notice may lead to restoration on the statutory timetable unless the claimant files an action seeking a court order. The operator must forward notices as required, act expeditiously where the statute requires, keep records, and reasonably implement a repeat-infringer termination policy. The current publisher has not published a verified designated agent/contact or demonstrated that these intake, review, forwarding, counter-notice, restoration, appeal, and repeat-infringer operations are live. SoundHub must not claim DMCA safe-harbor compliance until those operator requirements are completed. Do not send formal notices through public issue trackers."),
        ("Privacy, security, and deletion", "The app stores some settings, catalog data, and profile details on your Mac; SoundCloud credentials and optional session data use macOS Keychain. Signed-in SoundHub profile and catalog actions use the configured SoundHub backend. Network providers receive technical information when you use their services. No system can guarantee absolute security. Local data remains on the device until you remove it. The backend’s hosting, retention, account-deletion, and verified privacy-request process need publisher confirmation; see the privacy notice before providing personal information."),
        ("Prohibited conduct", "Do not use SoundHub to break laws, infringe rights, impersonate others, harass or threaten people, expose private information, probe or disrupt systems, evade limits, upload malicious files, or misrepresent your authority over material. Do not use another person’s account without permission."),
        ("Malware, tampering, and reverse engineering", "Do not create, install, upload, distribute, or use malware, trojans, credential stealers, hidden payloads, or maliciously altered SoundHub installers or app builds. Do not disable macOS security checks, bypass account/session protections, evade upload limits, inject code into SoundHub, interfere with trusted updates, or use modified clients to abuse SoundHub or providers. Use the official release source and follow macOS Gatekeeper warnings. Do not alter, patch, re-sign, redistribute, or remove ownership/security notices from SoundHub without permission. Reverse engineering is not treated as malware by itself and is restricted only to the extent applicable law permits; nothing here removes non-waivable interoperability, accessibility, security-testing, or other statutory rights. A signature check can detect some changes to an app bundle, but cannot reliably detect malware in general or someone inspecting code. These terms do not make the app tamper-proof."),
        ("Malware response and recovery", "The intended defense against a malicious SoundHub copy is a publisher-signed, Apple-notarized release and an update/download integrity check. If a future signed release can verify a genuine app-integrity mismatch, the planned response is a clear first warning with a chance to quit and reinstall from the official source. A separately confirmed second event may put SoundHub account and publishing actions into restricted recovery mode. Local user data must remain available for recovery or export. The app will not silently delete itself or user files. This response is not active in the current build: it has no publisher Developer ID signing identity or deployed integrity-verification system. A warning or legal clause cannot detect every malware variant, and inspecting software alone is not evidence of malware."),
        ("No professional or rights advice", "SoundHub does not determine whether a use is licensed, fair use, cleared by a publisher, or permitted by a provider. Nothing in the app grants music, performance, mechanical, synchronization, publicity, privacy, or other rights. Obtain independent advice where your use requires it."),
        ("Availability, warranty, and liability", "The app and service are supplied subject to applicable law and the license included with the product. To the extent law permits, the operator does not promise error-free or uninterrupted operation and is not responsible for third-party service changes or content users submit. Mandatory consumer rights remain in force. The operator’s legal identity, governing law, dispute process, warranty exclusions, liability limits, and any exceptions need jurisdiction-specific counsel review before final publication."),
        ("Changes and ending use", "The operator may change features or update these terms. Material changes should be dated and may require notice or fresh consent. If you do not accept an updated version, stop using the service. You may stop using the app at any time; account deletion and backend-data removal must be requested through a verified channel once the publisher establishes that process."),
        ("Questions and formal notices", "SoundHub is developed by Black Lion Studios, a subsidiary of Solid Art Entertainment, LLC. The company’s business mailing address and verified support, privacy, and copyright contact channels have not yet been published. The current legal contact page is not yet a reliable address for formal process or statutory requests."),
    ]
}

private struct SoundHubLegalConsentGate: View {
    @Binding var isChecked: Bool
    @State private var ageConfirmed = false
    let onReview: () -> Void
    let onDecline: () -> Void
    let onAccept: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.84).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26)).foregroundStyle(SoundHubPalette.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Before you use SoundHub")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("Latest update · December 28, 2026 · \(SoundHubLegalTerms.version)")
                            .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                    }
                }
                Text("Please review the terms and privacy information. SoundHub includes user-submitted music and optional SoundCloud and SoundHub account connections.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        legalBullet("Only upload or branch music and artwork you own or have permission to use. Composition and recording rights can be separate.")
                        legalBullet("You keep your rights. For signed-in uploads, you allow the limited hosting and processing needed to provide the SoundHub features you request.")
                        legalBullet("Song metadata and audio URLs you submit may be visible to other SoundHub users. Keep personal or confidential details out of public fields.")
                        legalBullet("SoundCloud is a separate service with its own terms and privacy practices. SoundHub is independent and not endorsed by SoundCloud.")
                        legalBullet("The app stores local profile/catalog data on this Mac. Connected account actions use the configured SoundHub backend. Review the detailed privacy notice for known data handling and publisher items still needing confirmation.")
                        legalBullet("SoundHub is developed by Black Lion Studios, a subsidiary of Solid Art Entertainment, LLC. The company address, governing-law details, and monitored privacy/copyright contacts are still being completed.")
                        legalBullet("Only download SoundHub from the official release source and heed macOS Gatekeeper warnings. The current build has no publisher Developer ID signature or notarization.")
                    }
                }
                .frame(maxHeight: 220)
                .padding(12)
                .background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 10))
                Button(action: onReview) {
                    Label("Read full terms and privacy details", systemImage: "arrow.up.right.square")
                }.buttonStyle(.link)
                Toggle("I have read and agree to the SoundHub terms and privacy notice.", isOn: $isChecked)
                    .font(.system(size: 11, weight: .medium))
                Toggle("I am at least 13. If I am a minor where I live, I have permission from a parent or guardian.", isOn: $ageConfirmed)
                    .font(.system(size: 11, weight: .medium))
                HStack {
                    Button("Decline and quit") { onDecline() }.buttonStyle(.bordered)
                    Spacer()
                    Button("Agree and continue") { onAccept() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!isChecked || !ageConfirmed)
                }
                Text("A dated PDF receipt will be saved on this Mac. You can export another copy from Profile. The receipt records your acknowledgment and is not a guarantee that every term is enforceable.")
                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(width: 590, height: 590)
            .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(SoundHubPalette.accent.opacity(0.28), lineWidth: 1))
            .foregroundStyle(.white)
        }
        .accessibilityAddTraits(.isModal)
    }

    private func legalBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(SoundHubPalette.accent).padding(.top, 1)
            Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SoundHubLegalDetailsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SoundHub terms and privacy")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text("Latest update · December 28, 2026 · version \(SoundHubLegalTerms.version)")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                }
                Spacer()
                Link("Legal center", destination: SoundHubLegalTerms.legalCenter)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(SoundHubLegalTerms.sections.enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section.0).font(.system(size: 13, weight: .semibold))
                            Text(section.1).font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Official guidance reviewed")
                            .font(.system(size: 13, weight: .semibold))
                        Link("FTC COPPA guidance", destination: URL(string: "https://www.ftc.gov/business-guidance/resources/complying-coppa-frequently-asked-questions")!)
                        Link("U.S. Copyright Office: Section 512", destination: URL(string: "https://www.copyright.gov/512/")!)
                        Link("17 U.S.C. § 1201: anti-circumvention and interoperability", destination: URL(string: "https://uscode.house.gov/us/usc/119-134/t17/s1201/")!)
                        Link("EU Software Directive: observation and interoperability", destination: URL(string: "https://eur-lex.europa.eu/legal-content/EN/ALL/?uri=celex:32009L0024")!)
                        Link("Apple App Review Guidelines: user-generated content", destination: URL(string: "https://developer.apple.com/app-store/review/guidelines/")!)
                        Link("EU GDPR: information to provide when collecting data", destination: URL(string: "https://eur-lex.europa.eu/legal-content/ENG/ALL/?uri=celex%3A32016R0679")!)
                        Link("California privacy notices", destination: URL(string: "https://cppa.ca.gov/pdf/general_notices.pdf")!)
                        Link("Apple: notarize macOS software before distribution", destination: URL(string: "https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution")!)
                    }.font(.system(size: 11))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(22)
        .background(SoundHubPalette.background)
        .foregroundStyle(.white)
    }
}

private enum SoundHubLegalReceipt {
    static func write(acceptedAt: Date, version: String, userName: String) -> URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let url = documents.appendingPathComponent("SoundHub Legal Notices.pdf", isDirectory: false)
        return write(to: url, acceptedAt: acceptedAt, version: version, userName: userName)
    }

    @discardableResult
    static func write(to url: URL, acceptedAt: Date, version: String, userName: String) -> URL? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let account = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let receipt = """
        SOUNDHUB — USER CONSENT RECEIPT

        Consent recorded: \(formatter.string(from: acceptedAt)) (UTC)
        Latest update: December 28, 2026 · terms and notice version \(version)
        SoundHub account or local profile name: \(account.isEmpty ? "Not provided" : account)
        Application: SoundHub for macOS · version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")

        The user selected “I have read and agree to the SoundHub terms and privacy notice,” confirmed the displayed minimum-age/guardian-permission statement, and then selected “Agree and continue” in the app.

        The acknowledgment covered the terms and privacy notice shown in the app, including the free, limited software-use permission; user responsibility for music and artwork rights; the limited license needed to host and operate user-submitted content; visibility of submitted song information; SoundCloud and other third-party services; local and backend data handling; account and content restrictions; copyright notices and counter-notices; and restrictions against malware and maliciously altered builds. Reverse engineering alone is not treated as malware, and applicable statutory rights remain. The terms disclose that the first-warning/second-recovery response is not active in the current build, which lacks publisher Developer ID signing and notarization.

        SoundHub stores this receipt locally on the Mac. This PDF is a record of the app’s acknowledgment event. It is not a cryptographic signature, does not prove the identity of the person operating the Mac, and does not establish that every term is enforceable or that required publisher, privacy, copyright, or jurisdiction-specific compliance steps are complete.

        Developer: Black Lion Studios, a subsidiary of Solid Art Entertainment, LLC. The company’s address, formation jurisdiction, governing law, and monitored legal/privacy/copyright contacts still need to be published and verified.
        Legal center: \(SoundHubLegalTerms.legalCenter.absoluteString)
        """

        let page = ConsentReceiptView(text: receipt)
        page.frame = NSRect(x: 0, y: 0, width: 612, height: 792)
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 792)
        info.leftMargin = 42
        info.rightMargin = 42
        info.topMargin = 40
        info.bottomMargin = 40
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey(rawValue: "NSPrintJobSavingURL")] = url
        let operation = NSPrintOperation(view: page, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        return operation.run() ? url : nil
    }
}

private final class ConsentReceiptView: NSView {
    private let text: String

    init(text: String) {
        self.text = text
        super.init(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let heading = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.black,
            .paragraphStyle: {
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 4
                return style
            }()
        ])
        heading.draw(in: bounds.insetBy(dx: 42, dy: 42))
    }
}

private struct SoundHubFirstRunWelcomeView: View {
    let onExplore: () -> Void
    let onConnectSoundCloud: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path").font(.system(size: 28)).foregroundStyle(SoundHubPalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to SoundHub").font(.system(size: 23, weight: .bold, design: .rounded))
                    Text("A quick start, whenever you’re ready.")
                        .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                firstRunFeature("Discover music", "Browse and search the SoundHub catalog without connecting another account.", symbol: "sparkle.magnifyingglass")
                firstRunFeature("Connect SoundCloud when you choose", "Your uploads, likes, and playlists are optional. You can connect later from Profile.", symbol: "waveform")
                firstRunFeature("Create and branch tracks", "Sign in to a configured SoundHub service to publish tracks, branch existing songs, and sync your member library.", symbol: "point.3.connected.trianglepath.dotted")
            }
            Spacer(minLength: 0)
            HStack {
                Button("Connect SoundCloud") { onConnectSoundCloud() }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Start exploring") { onExplore() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .background(SoundHubPalette.background)
        .foregroundStyle(.white)
    }

    private func firstRunFeature(_ title: String, _ detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(SoundHubPalette.accent)
                .frame(width: 23)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct SoundCloudWelcomeSheet: View {
    @EnvironmentObject private var account: SoundCloudAccountModel
    @Environment(\.dismiss) private var dismiss
    let onManageCredentials: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 13) {
                Image("SoundHubMark").resizable().scaledToFit().frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to SoundHub").font(.system(size: 23, weight: .bold, design: .rounded))
                    Text("Connect your SoundCloud account to load your music library.")
                        .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("What you can do")
                    .font(.system(size: 12, weight: .semibold))
                Label("Browse and search your SoundCloud uploads", systemImage: "checkmark.circle.fill")
                Label("Refresh your library and load more tracks", systemImage: "checkmark.circle.fill")
                Label("Open any track directly on SoundCloud", systemImage: "checkmark.circle.fill")
                Label("Choose whether this Mac signs in automatically", systemImage: "checkmark.circle.fill")
            }
            .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 11) {
                Text("Your SoundCloud Client ID, Client Secret, and callback URL are managed in Profile.")
                    .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                Link("Open SoundCloud developer apps", destination: URL(string: "https://soundcloud.com/you/apps")!)
                if let message = account.errorMessage {
                    Text(message).font(.system(size: 11)).foregroundStyle(.red)
                }
            }
            HStack {
                Button("Continue without signing in") { dismiss() }.buttonStyle(.bordered)
                Button("Set up in Profile") {
                    dismiss()
                    onManageCredentials()
                }.buttonStyle(.bordered)
                Spacer()
            }
        }
        .padding(26)
        .frame(width: 560)
        .background(SoundHubPalette.background)
    }
}

private struct SoundCloudLibraryView: View {
    private struct RemovedPlaylistTrack {
        let track: SoundCloudLibraryTrack
        let originalIndex: Int
    }

    private struct PlaylistRemovalUndo {
        let playlistID: UUID
        let playlistName: String
        let tracks: [RemovedPlaylistTrack]
    }

    @EnvironmentObject private var soundCloudAccount: SoundCloudAccountModel
    @EnvironmentObject private var soundCloudPlayback: SoundCloudPlaybackController
    @EnvironmentObject private var playlistStore: SoundCloudPlaylistStore
    let searchText: String
    let onManageCredentials: () -> Void
    let onPlayTrack: (SoundCloudLibraryTrack, Bool) -> Void
    let onImportTrack: (SoundCloudLibraryTrack) -> Void
    let canImportToSoundHub: Bool
    let onClearSearch: () -> Void
    let resolvingTrackIDs: Set<String>
    @Binding var showingUploadSheet: Bool
    @Binding var showingNewPlaylistSheet: Bool
    @State private var section = SoundCloudLibrarySection.uploads
    @State private var searchTask: Task<Void, Never>?
    @State private var sort = SoundCloudTrackSort(
        rawValue: UserDefaults.standard.string(forKey: "SoundHubSoundCloudTrackSort") ?? ""
    ) ?? .newest
    @State private var visibilityFilter = SoundCloudVisibilityFilter(
        rawValue: UserDefaults.standard.string(forKey: "SoundHubSoundCloudVisibilityFilter") ?? ""
    ) ?? .all
    @State private var durationFilter = SoundCloudDurationFilter(
        rawValue: UserDefaults.standard.string(forKey: "SoundHubSoundCloudDurationFilter") ?? ""
    ) ?? .any
    @State private var genreFilter = UserDefaults.standard.string(forKey: "SoundHubSoundCloudGenreFilter") ?? "All genres"
    @State private var selectedTrack: SoundCloudLibraryTrack?
    @State private var editingTrack: SoundCloudLibraryTrack?
    @State private var selectedPlaylistID: UUID?
    @State private var playlistToRename: SoundCloudLocalPlaylist?
    @State private var pinnedPlaylistIDs = Set(UserDefaults.standard.stringArray(forKey: "SoundHubPinnedPlaylistIDs") ?? [])
    @State private var isSelectingTracks = false
    @State private var selectedTrackIDs = Set<String>()
    @State private var playlistRemovalUndo: PlaylistRemovalUndo?
    @State private var isQueueingSelection = false
    @State private var queueingSelectionProgress = 0
    @State private var queueingSelectionTotal = 0
    @State private var selectionQueueMessage: String?
    @State private var isCompactRows = UserDefaults.standard.bool(forKey: "SoundHubCompactSoundCloudRows")

    private var orderedPlaylists: [SoundCloudLocalPlaylist] {
        playlistStore.playlists.enumerated().sorted { left, right in
            let leftIsPinned = pinnedPlaylistIDs.contains(left.element.id.uuidString)
            let rightIsPinned = pinnedPlaylistIDs.contains(right.element.id.uuidString)
            if leftIsPinned != rightIsPinned { return leftIsPinned }
            return left.offset < right.offset
        }.map(\.element)
    }

    private func togglePlaylistPin(_ playlist: SoundCloudLocalPlaylist) {
        let identifier = playlist.id.uuidString
        if pinnedPlaylistIDs.contains(identifier) {
            pinnedPlaylistIDs.remove(identifier)
        } else {
            pinnedPlaylistIDs.insert(identifier)
        }
        UserDefaults.standard.set(pinnedPlaylistIDs.sorted(), forKey: "SoundHubPinnedPlaylistIDs")
    }

    private var availableGenres: [String] {
        ["All genres"] + Array(Set(sectionTracks.compactMap(\.genre).filter { !$0.isEmpty }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var sectionTracks: [SoundCloudLibraryTrack] {
        switch section {
        case .explore: soundCloudAccount.searchResults
        case .uploads: soundCloudAccount.tracks
        case .likes: soundCloudAccount.likedTracks
        case .recent: soundCloudAccount.recentlyPlayedTracks
        case .playlists: selectedPlaylist?.tracks ?? []
        }
    }

    private var selectedPlaylist: SoundCloudLocalPlaylist? {
        guard let selectedPlaylistID else { return nil }
        return playlistStore.playlists.first { $0.id == selectedPlaylistID }
    }

    private var visibleTracks: [SoundCloudLibraryTrack] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchedTracks = query.isEmpty ? sectionTracks : sectionTracks.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            ($0.user?.username?.localizedCaseInsensitiveContains(query) ?? false) ||
            ($0.genre?.localizedCaseInsensitiveContains(query) ?? false) ||
            ($0.trackDescription?.localizedCaseInsensitiveContains(query) ?? false)
        }
        let filteredTracks = searchedTracks.filter { track in
            let matchesGenre = genreFilter == "All genres" || track.genre == genreFilter
            let matchesVisibility: Bool
            switch visibilityFilter {
            case .all: matchesVisibility = true
            case .publicTracks: matchesVisibility = track.sharing?.lowercased() == "public"
            case .privateTracks: matchesVisibility = track.sharing?.lowercased() == "private"
            }
            let duration = track.duration ?? 0
            let matchesDuration: Bool
            switch durationFilter {
            case .any: matchesDuration = true
            case .short: matchesDuration = duration > 0 && duration < 3 * 60 * 1000
            case .medium: matchesDuration = duration >= 3 * 60 * 1000 && duration <= 10 * 60 * 1000
            case .long: matchesDuration = duration > 10 * 60 * 1000
            }
            return matchesGenre && matchesVisibility && matchesDuration
        }
        switch sort {
        case .newest:
            return filteredTracks
        case .title:
            return filteredTracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .longest:
            return filteredTracks.sorted { ($0.duration ?? 0) > ($1.duration ?? 0) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SoundCloud").font(.system(size: 27, weight: .bold, design: .rounded))
                    Text("Browse and manage the music in your SoundCloud account.")
                        .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
                }
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                    Text("Your SoundCloud library").font(.system(size: 16, weight: .semibold))
                        Spacer()
                        if soundCloudAccount.isConnected {
                            Button("Upload track") { showingUploadSheet = true }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                            Button("Sign out") { Task { await soundCloudAccount.disconnect() } }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    if let username = soundCloudAccount.username {
                        Label("Connected as \(username)", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(SoundHubPalette.accent)
                    }
                    if !soundCloudAccount.isConnected {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Connect your SoundCloud account")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                            Text("Add your SoundCloud app credentials in Profile, then connect directly to your account.")
                                .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                            Button("Manage SoundCloud connection in Profile", action: onManageCredentials)
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SoundHubPalette.raised, in: RoundedRectangle(cornerRadius: 11))
                    } else {
                        Picker("Library", selection: $section) {
                            ForEach(SoundCloudLibrarySection.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        if section == .playlists {
                            if let selectedPlaylist {
                                HStack {
                                    Button("All playlists") { selectedPlaylistID = nil }
                                        .buttonStyle(.plain).foregroundStyle(SoundHubPalette.accent)
                                    Text("/ \(selectedPlaylist.name)").foregroundStyle(SoundHubPalette.muted)
                                    Spacer()
                                    Button {
                                        queueTracks(selectedPlaylist.tracks, replaceQueue: true)
                                    } label: {
                                        Label("Play playlist", systemImage: "play.fill")
                                    }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                    .disabled(selectedPlaylist.tracks.isEmpty || isQueueingSelection)
                                    .help("Replace the current queue and play this playlist")
                                    Button {
                                        queueTracks(selectedPlaylist.tracks, replaceQueue: false)
                                    } label: {
                                        Label("Add all", systemImage: "text.badge.plus")
                                    }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .disabled(selectedPlaylist.tracks.isEmpty || isQueueingSelection)
                                    .help("Add this playlist after the current queue")
                                    if isQueueingSelection {
                                        Text("\(queueingSelectionProgress)/\(queueingSelectionTotal)")
                                            .font(.system(size: 9).monospacedDigit())
                                            .foregroundStyle(SoundHubPalette.muted)
                                    }
                                    Menu {
                                        Button("Rename playlist") { playlistToRename = selectedPlaylist }
                                        Button("Duplicate playlist") {
                                            _ = playlistStore.duplicatePlaylist(selectedPlaylist.id)
                                            selectedPlaylistID = nil
                                        }
                                        Divider()
                                        Button("Delete playlist", role: .destructive) {
                                            playlistStore.deletePlaylist(selectedPlaylist.id)
                                            pinnedPlaylistIDs.remove(selectedPlaylist.id.uuidString)
                                            UserDefaults.standard.set(pinnedPlaylistIDs.sorted(), forKey: "SoundHubPinnedPlaylistIDs")
                                            selectedPlaylistID = nil
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .frame(width: 30, height: 26)
                                    }
                                    .menuStyle(.borderlessButton)
                                    .help("Playlist actions")
                                    .accessibilityLabel("Actions for playlist \(selectedPlaylist.name)")
                                }.font(.system(size: 11, weight: .medium))
                            } else {
                                HStack {
                                    Text("Your local playlists")
                                        .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                                    Spacer()
                                    Button("New playlist") { showingNewPlaylistSheet = true }
                                        .buttonStyle(.borderedProminent).controlSize(.small)
                                }
                                ForEach(orderedPlaylists) { playlist in
                                    let isPinned = pinnedPlaylistIDs.contains(playlist.id.uuidString)
                                    HStack(spacing: 9) {
                                        AsyncImage(url: playlist.tracks.first?.artworkURL.flatMap(URL.init(string:))) { phase in
                                            if let image = phase.image {
                                                image.resizable().scaledToFill()
                                            } else {
                                                Image(systemName: "music.note.list")
                                                    .foregroundStyle(SoundHubPalette.accent)
                                            }
                                        }
                                        .frame(width: 42, height: 42)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay(alignment: .topTrailing) {
                                            if isPinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.system(size: 8, weight: .bold))
                                                    .foregroundStyle(SoundHubPalette.accent)
                                                    .padding(3)
                                                    .background(SoundHubPalette.background, in: Circle())
                                                    .offset(x: 3, y: -3)
                                            }
                                        }
                                        .accessibilityHidden(true)
                                        Button {
                                            selectedPlaylistID = playlist.id
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(playlist.name).font(.system(size: 11, weight: .semibold))
                                                Text("\(playlist.tracks.count) tracks")
                                                    .font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
                                            }
                                        }.buttonStyle(.plain)
                                        Spacer()
                                        Button { togglePlaylistPin(playlist) } label: {
                                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                        }
                                        .buttonStyle(.bordered).controlSize(.small)
                                        .help(isPinned ? "Unpin \(playlist.name)" : "Pin \(playlist.name)")
                                        .accessibilityLabel(isPinned ? "Unpin playlist \(playlist.name)" : "Pin playlist \(playlist.name)")
                                        .accessibilityValue(isPinned ? "Pinned" : "Not pinned")
                                        Menu {
                                            Button("Duplicate playlist") {
                                                _ = playlistStore.duplicatePlaylist(playlist.id)
                                            }
                                            Button("Rename playlist") { playlistToRename = playlist }
                                            Divider()
                                            Button("Delete playlist", role: .destructive) {
                                                playlistStore.deletePlaylist(playlist.id)
                                                pinnedPlaylistIDs.remove(playlist.id.uuidString)
                                                UserDefaults.standard.set(pinnedPlaylistIDs.sorted(), forKey: "SoundHubPinnedPlaylistIDs")
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .frame(width: 30, height: 26)
                                        }
                                        .menuStyle(.borderlessButton)
                                        .help("Playlist actions")
                                        .accessibilityLabel("Actions for playlist \(playlist.name)")
                                    }.padding(9).background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 8))
                                }
                                if playlistStore.playlists.isEmpty {
                                    Text("Create a playlist to organize SoundCloud tracks on this Mac.")
                                        .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted).padding(15)
                                }
                            }
                        }
                        if section != .playlists || selectedPlaylist != nil {
                            HStack {
                                Text("\(visibleTracks.count) of \(sectionTracks.count) \(section.rawValue.lowercased())")
                                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                                Spacer()
                                if section != .playlists {
                                    Picker("Sort uploads", selection: $sort) {
                                        ForEach(SoundCloudTrackSort.allCases) { option in
                                            Text(option.title).tag(option)
                                        }
                                    }
                                    .labelsHidden().pickerStyle(.menu).frame(width: 115)
                                    Menu {
                                        Picker("Genre", selection: $genreFilter) {
                                            ForEach(availableGenres, id: \.self) { Text($0).tag($0) }
                                        }
                                        Picker("Visibility", selection: $visibilityFilter) {
                                            ForEach(SoundCloudVisibilityFilter.allCases) { Text($0.rawValue).tag($0) }
                                        }
                                        Picker("Duration", selection: $durationFilter) {
                                            ForEach(SoundCloudDurationFilter.allCases) { Text($0.rawValue).tag($0) }
                                        }
                                        Button("Reset filters") {
                                            genreFilter = "All genres"
                                            visibilityFilter = .all
                                            durationFilter = .any
                                        }
                                    } label: {
                                        Label("Filter", systemImage: "line.3.horizontal.decrease.circle")
                                    }
                                    .menuStyle(.borderlessButton).help("Filter by genre, visibility, and length")
                                    Toggle(isOn: $isCompactRows) {
                                        Label(isCompactRows ? "Comfortable rows" : "Compact rows",
                                              systemImage: isCompactRows ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                                    }
                                    .toggleStyle(.button)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help(isCompactRows ? "Show larger artwork and more row spacing" : "Fit more tracks in the window")
                                    Button {
                                        Task { await refreshCurrentSection() }
                                    } label: {
                                        if soundCloudAccount.isBusy { ProgressView().controlSize(.small) }
                                        else { Label("Refresh", systemImage: "arrow.clockwise") }
                                    }
                                    .buttonStyle(.bordered).controlSize(.small).disabled(soundCloudAccount.isBusy)
                                }
                            }
                            HStack(spacing: 8) {
                                Button(isSelectingTracks ? "Done selecting" : "Select tracks") {
                                    isSelectingTracks.toggle()
                                    selectedTrackIDs.removeAll()
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                                .accessibilityLabel(isSelectingTracks ? "Finish selecting tracks" : "Select tracks for playlist actions")
                                if isSelectingTracks {
                                    Text("\(selectedTrackIDs.count) selected")
                                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                                    Spacer(minLength: 0)
                                    Button {
                                        queueSelectedTracks()
                                    } label: {
                                        HStack(spacing: 5) {
                                            if isQueueingSelection { ProgressView().controlSize(.mini) }
                                            Text(isQueueingSelection
                                                 ? "Resolving \(queueingSelectionProgress)/\(queueingSelectionTotal)…"
                                                 : "Queue selected")
                                        }
                                    }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                    .disabled(selectedTrackIDs.isEmpty || isQueueingSelection)
                                    .help("Resolve and add the selected SoundCloud tracks in order")
                                    Button("Select visible") {
                                        selectedTrackIDs = Set(visibleTracks.map(\.id))
                                    }
                                    .buttonStyle(.plain).font(.system(size: 10, weight: .medium))
                                    .disabled(visibleTracks.isEmpty || isQueueingSelection)
                                    if !selectedTrackIDs.isEmpty {
                                        if let selectedPlaylist {
                                            Button("Remove selected", role: .destructive) {
                                                removePlaylistTracks(selectedTrackIDs, from: selectedPlaylist)
                                            }
                                            .buttonStyle(.bordered).controlSize(.small)
                                            .accessibilityHint("Removes the selected tracks from this playlist")
                                        } else if !playlistStore.playlists.isEmpty {
                                            Menu {
                                                ForEach(playlistStore.playlists) { playlist in
                                                    Button(playlist.name) { addSelectedTracks(to: playlist) }
                                                }
                                            } label: {
                                                Label("Add to playlist", systemImage: "music.note.list")
                                            }
                                            .menuStyle(.borderlessButton)
                                            .accessibilityLabel("Add selected tracks to a playlist")
                                        }
                                    }
                                }
                                if let playlistRemovalUndo {
                                    Spacer(minLength: 0)
                                    Text("Removed \(playlistRemovalUndo.tracks.count) from \(playlistRemovalUndo.playlistName)")
                                        .font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                                    Button("Undo") { undoPlaylistRemoval() }
                                        .buttonStyle(.bordered).controlSize(.small)
                                        .accessibilityLabel("Undo removal of \(playlistRemovalUndo.tracks.count) tracks")
                                }
                            }
                            if let selectionQueueMessage {
                                Text(selectionQueueMessage)
                                    .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                            }
                        }
                        LazyVStack(spacing: 5) {
                        ForEach(visibleTracks) { track in
                            HStack(spacing: 11) {
                                if isSelectingTracks {
                                    Button {
                                        if selectedTrackIDs.contains(track.id) {
                                            selectedTrackIDs.remove(track.id)
                                        } else {
                                            selectedTrackIDs.insert(track.id)
                                        }
                                    } label: {
                                        Image(systemName: selectedTrackIDs.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedTrackIDs.contains(track.id) ? SoundHubPalette.accent : SoundHubPalette.muted)
                                            .frame(width: 26, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(selectedTrackIDs.contains(track.id)
                                                       ? "Deselect \(track.title)"
                                                       : "Select \(track.title)")
                                    .accessibilityValue(selectedTrackIDs.contains(track.id) ? "Selected" : "Not selected")
                                }
                                AsyncImage(url: track.artworkURL.flatMap(URL.init(string:))) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() }
                                    else { Image(systemName: "waveform").foregroundStyle(SoundHubPalette.accent) }
                                }
                                .frame(width: isCompactRows ? 32 : 42, height: isCompactRows ? 32 : 42)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    Text([track.artist ?? track.user?.username, track.genre].compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    onPlayTrack(track, false)
                                } label: {
                                    if resolvingTrackIDs.contains(track.id) {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: soundCloudPlayback.currentTrack?.id == track.id && soundCloudPlayback.isPlaying
                                              ? "pause.fill" : "play.fill")
                                    }
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                                .help("Play \(track.title) in SoundHub")
                                .accessibilityLabel(soundCloudPlayback.currentTrack?.id == track.id && soundCloudPlayback.isPlaying
                                                   ? "Pause \(track.title)" : "Play \(track.title)")
                                Button {
                                    onPlayTrack(track, true)
                                } label: { Image(systemName: "text.badge.plus") }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .help("Add \(track.title) to the queue")
                                Menu {
                                    Button("Track details") { selectedTrack = track }
                                    Button("Create SoundHub song…") { onImportTrack(track) }
                                        .disabled(!canImportToSoundHub || !track.isPubliclyShareable)
                                        .help("Create a SoundHub song using this public SoundCloud track")
                                    if section == .uploads {
                                        Menu("Add to playlist") {
                                            ForEach(playlistStore.playlists) { playlist in
                                                Button(playlist.name) {
                                                    _ = playlistStore.addTrack(track, to: playlist.id)
                                                }
                                            }
                                            Button("New playlist…") { showingNewPlaylistSheet = true }
                                        }
                                        Button("Edit track details") { editingTrack = track }
                                    }
                                    if section == .playlists, let selectedPlaylist,
                                       let trackIndex = selectedPlaylist.tracks.firstIndex(where: { $0.id == track.id }) {
                                        Button("Move earlier") {
                                            playlistStore.moveTrack(in: selectedPlaylist.id, from: trackIndex, to: trackIndex - 1)
                                        }
                                        .disabled(trackIndex == 0)
                                        Button("Move later") {
                                            playlistStore.moveTrack(in: selectedPlaylist.id, from: trackIndex, to: trackIndex + 1)
                                        }
                                        .disabled(trackIndex >= selectedPlaylist.tracks.count - 1)
                                        Divider()
                                        Button("Remove from playlist", role: .destructive) {
                                            removePlaylistTracks([track.id], from: selectedPlaylist)
                                        }
                                    }
                                    if let permalink = track.permalinkURL, let url = URL(string: permalink) {
                                        Button("Open on SoundCloud") { NSWorkspace.shared.open(url) }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .frame(width: 30, height: 26)
                                }
                                .menuStyle(.borderlessButton)
                                .help("More actions for \(track.title)")
                                .accessibilityLabel("More actions for \(track.title)")
                            }
                            .padding(isCompactRows ? 5 : 9)
                            .background(SoundHubPalette.background, in: RoundedRectangle(cornerRadius: 9))
                        }
                        }
                        loadMoreLibraryButton
                        if section != .playlists && soundCloudAccount.isConnected && sectionTracks.isEmpty && !soundCloudAccount.isBusy {
                            VStack(spacing: 8) {
                                Image(systemName: "waveform").font(.system(size: 25)).foregroundStyle(SoundHubPalette.muted)
                                Text(emptyTitle).font(.system(size: 13, weight: .semibold))
                                Text(emptyMessage)
                                    .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                            }.frame(maxWidth: .infinity).padding(24)
                        } else if section == .playlists && selectedPlaylist != nil && sectionTracks.isEmpty {
                            Text("This playlist is empty. Add tracks from Uploads.")
                                .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted).padding(16)
                        } else if soundCloudAccount.isConnected && visibleTracks.isEmpty && !searchText.isEmpty {
                            VStack(spacing: 8) {
                                Text("No tracks match “\(searchText)”.")
                                    .font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                                Button("Clear search", action: onClearSearch)
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            .frame(maxWidth: .infinity).padding(16)
                        } else if soundCloudAccount.isConnected && visibleTracks.isEmpty && !sectionTracks.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 22)).foregroundStyle(SoundHubPalette.muted)
                                Text("No tracks match these filters.")
                                    .font(.system(size: 12, weight: .semibold))
                                Button("Reset filters") {
                                    genreFilter = "All genres"
                                    visibilityFilter = .all
                                    durationFilter = .any
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                            .frame(maxWidth: .infinity).padding(18)
                        }
                    }
                    Text(soundCloudAccount.statusMessage)
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                    if let error = soundCloudAccount.errorMessage {
                        Text(error).font(.system(size: 10)).foregroundStyle(.red)
                    }
                }
                .padding(17).frame(maxWidth: 700, alignment: .leading)
                .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 14))
            }.padding(28)
        }
        .onAppear {
            if soundCloudAccount.isConnected {
                Task { await soundCloudAccount.loadUploads() }
            }
        }
        .onChange(of: section) { _ in
            isSelectingTracks = false
            selectedTrackIDs.removeAll()
            Task { await refreshCurrentSection() }
        }
        .onChange(of: searchText) { query in
            scheduleExploreSearch(query)
        }
        .onChange(of: selectedPlaylistID) { _ in
            isSelectingTracks = false
            selectedTrackIDs.removeAll()
        }
        .onChange(of: sort) { newSort in
            UserDefaults.standard.set(newSort.rawValue, forKey: "SoundHubSoundCloudTrackSort")
        }
        .onChange(of: genreFilter) { newGenre in
            UserDefaults.standard.set(newGenre, forKey: "SoundHubSoundCloudGenreFilter")
        }
        .onChange(of: availableGenres) { genres in
            guard !soundCloudAccount.isBusy || !sectionTracks.isEmpty,
                  !genres.contains(genreFilter) else { return }
            genreFilter = "All genres"
        }
        .onChange(of: visibilityFilter) { newFilter in
            UserDefaults.standard.set(newFilter.rawValue, forKey: "SoundHubSoundCloudVisibilityFilter")
        }
        .onChange(of: durationFilter) { newFilter in
            UserDefaults.standard.set(newFilter.rawValue, forKey: "SoundHubSoundCloudDurationFilter")
        }
        .onChange(of: isCompactRows) { compact in
            UserDefaults.standard.set(compact, forKey: "SoundHubCompactSoundCloudRows")
        }
        .sheet(item: $selectedTrack) { track in
            SoundCloudTrackDetailView(track: track,
                                      onPlay: { onPlayTrack(track, false) },
                                      onQueue: { onPlayTrack(track, true) },
                                      onImport: { onImportTrack(track) },
                                      canImportToSoundHub: canImportToSoundHub)
        }
        .sheet(item: $editingTrack) { track in
            SoundCloudTrackEditSheet(track: track)
                .environmentObject(soundCloudAccount)
        }
        .sheet(isPresented: $showingUploadSheet) {
            SoundCloudUploadSheet()
                .environmentObject(soundCloudAccount)
        }
        .sheet(isPresented: $showingNewPlaylistSheet) {
            SoundCloudNewPlaylistSheet { playlistName in
                if let createdID = playlistStore.createPlaylist(name: playlistName) {
                    selectedPlaylistID = createdID
                    section = .playlists
                }
            }
        }
        .sheet(item: $playlistToRename) { playlist in
            SoundCloudRenamePlaylistSheet(playlist: playlist) { updatedName in
                _ = playlistStore.renamePlaylist(playlist.id, to: updatedName)
            }
        }
    }

    private func scheduleExploreSearch(_ query: String) {
        guard section == .explore else { return }
        searchTask?.cancel()
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask = Task {
            do { try await Task.sleep(nanoseconds: 350_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            while soundCloudAccount.isBusy && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled else { return }
            await soundCloudAccount.searchTracks(query: trimmedQuery)
        }
    }

    @ViewBuilder
    private var loadMoreLibraryButton: some View {
        if section == .uploads && soundCloudAccount.hasMoreTracks {
            Button { Task { await soundCloudAccount.loadMore() } } label: {
                HStack { Spacer(); if soundCloudAccount.isBusy { ProgressView().controlSize(.small) }; Text(soundCloudAccount.isBusy ? "Loading…" : "Load more uploads"); Spacer() }
            }.buttonStyle(.bordered).disabled(soundCloudAccount.isBusy)
        } else if section == .likes && soundCloudAccount.hasMoreLikedTracks {
            Button { Task { await soundCloudAccount.loadMoreLikedTracks() } } label: {
                HStack { Spacer(); if soundCloudAccount.isBusy { ProgressView().controlSize(.small) }; Text(soundCloudAccount.isBusy ? "Loading…" : "Load more liked tracks"); Spacer() }
            }.buttonStyle(.bordered).disabled(soundCloudAccount.isBusy)
        } else if section == .explore && soundCloudAccount.hasMoreSearchResults {
            Button { Task { await soundCloudAccount.loadMoreSearchResults() } } label: {
                HStack { Spacer(); if soundCloudAccount.isBusy { ProgressView().controlSize(.small) }; Text(soundCloudAccount.isBusy ? "Loading…" : "Load more results"); Spacer() }
            }.buttonStyle(.bordered).disabled(soundCloudAccount.isBusy)
        }
    }

    private var emptyTitle: String {
        switch section {
        case .explore: searchText.isEmpty ? "Search SoundCloud" : "No tracks found"
        case .uploads: "No uploads yet"
        case .likes: "No liked tracks found"
        case .recent: "Nothing played recently"
        case .playlists: "No playlist tracks"
        }
    }

    private var emptyMessage: String {
        switch section {
        case .explore: searchText.isEmpty
            ? "Search public SoundCloud tracks by title, artist, or genre."
            : "Try another search or broaden the terms."
        case .uploads: "Tracks you upload to SoundCloud will appear here."
        case .likes: "Tracks you like on SoundCloud will appear here."
        case .recent: "Play a SoundCloud track and it will appear in your history."
        case .playlists: "Choose a playlist or add tracks from Uploads."
        }
    }

    private func queueSelectedTracks() {
        let tracks = sectionTracks.filter { selectedTrackIDs.contains($0.id) }
        queueTracks(tracks, replaceQueue: false)
    }

    private func queueTracks(_ tracks: [SoundCloudLibraryTrack], replaceQueue: Bool) {
        guard !tracks.isEmpty, !isQueueingSelection else { return }

        isQueueingSelection = true
        queueingSelectionProgress = 0
        queueingSelectionTotal = tracks.count
        selectionQueueMessage = nil
        Task {
            var playableTracks: [SoundCloudPlayableTrack] = []
            var failures: [String] = []
            for track in tracks {
                do {
                    let playableURL = try await soundCloudAccount.playableURL(for: track)
                    if let playable = SoundCloudPlayableTrack(
                        id: track.id,
                        title: track.title,
                        artist: track.artist ?? track.user?.username ?? "Unknown artist",
                        artworkURL: track.artworkURL.flatMap(URL.init(string:)),
                        sourceURL: track.permalinkURL.flatMap(URL.init(string:)),
                        playableURL: playableURL
                    ) {
                        playableTracks.append(playable)
                    }
                } catch {
                    failures.append(track.title)
                    if !soundCloudAccount.isConnected { break }
                }
                queueingSelectionProgress += 1
            }

            if !playableTracks.isEmpty {
                if replaceQueue || soundCloudPlayback.currentTrack == nil {
                    soundCloudPlayback.playQueue(playableTracks)
                } else {
                    soundCloudPlayback.append(playableTracks)
                }
                selectedTrackIDs.removeAll()
                isSelectingTracks = false
            }
            let resolvedCount = playableTracks.count
            if failures.isEmpty {
                selectionQueueMessage = replaceQueue
                    ? "Started playlist with \(resolvedCount) track\(resolvedCount == 1 ? "" : "s")."
                    : "Added \(resolvedCount) track\(resolvedCount == 1 ? "" : "s") to the queue."
            } else {
                selectionQueueMessage = "Queued \(resolvedCount); couldn't resolve \(failures.prefix(3).joined(separator: ", "))\(failures.count > 3 ? " and \(failures.count - 3) more" : "")."
            }
            isQueueingSelection = false
        }
    }

    private func refreshCurrentSection() async {
        switch section {
        case .explore: await soundCloudAccount.searchTracks(query: searchText)
        case .uploads: await soundCloudAccount.loadUploads()
        case .likes: await soundCloudAccount.loadLikedTracks()
        case .recent: await soundCloudAccount.loadRecentlyPlayed()
        case .playlists: break
        }
    }

    private func addSelectedTracks(to playlist: SoundCloudLocalPlaylist) {
        let tracksToAdd = visibleTracks.filter { selectedTrackIDs.contains($0.id) }
        guard !tracksToAdd.isEmpty else { return }
        for track in tracksToAdd {
            _ = playlistStore.addTrack(track, to: playlist.id)
        }
        selectedTrackIDs.removeAll()
        isSelectingTracks = false
    }

    private func removePlaylistTracks(_ trackIDs: Set<String>, from playlist: SoundCloudLocalPlaylist) {
        let removedTracks = playlist.tracks.enumerated().compactMap { index, track in
            trackIDs.contains(track.id) ? RemovedPlaylistTrack(track: track, originalIndex: index) : nil
        }
        guard !removedTracks.isEmpty else { return }
        for removed in removedTracks.sorted(by: { $0.originalIndex > $1.originalIndex }) {
            playlistStore.removeTrack(removed.track.id, from: playlist.id)
        }
        playlistRemovalUndo = PlaylistRemovalUndo(playlistID: playlist.id,
                                                  playlistName: playlist.name,
                                                  tracks: removedTracks.sorted { $0.originalIndex < $1.originalIndex })
        selectedTrackIDs.subtract(trackIDs)
    }

    private func undoPlaylistRemoval() {
        guard let undo = playlistRemovalUndo else { return }
        for removed in undo.tracks.sorted(by: { $0.originalIndex < $1.originalIndex }) {
            _ = playlistStore.restoreTrack(removed.track, to: undo.playlistID, at: removed.originalIndex)
        }
        playlistRemovalUndo = nil
    }

}

private struct SoundCloudTrackDetailView: View {
    let track: SoundCloudLibraryTrack
    let onPlay: () -> Void
    let onQueue: () -> Void
    let onImport: () -> Void
    let canImportToSoundHub: Bool
    @Environment(\.dismiss) private var dismiss

    private var durationLabel: String? {
        guard let duration = track.duration, duration > 0 else { return nil }
        let seconds = duration / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(alignment: .top, spacing: 15) {
                    AsyncImage(url: track.artworkURL.flatMap(URL.init(string:))) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Image(systemName: "waveform").font(.system(size: 40)).foregroundStyle(SoundHubPalette.accent) }
                    }
                    .frame(width: 108, height: 108).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 7) {
                        Text(track.title).font(.system(size: 21, weight: .bold, design: .rounded))
                        Text(track.artist ?? track.user?.username ?? "SoundCloud")
                            .font(.system(size: 12)).foregroundStyle(SoundHubPalette.muted)
                        HStack(spacing: 10) {
                            if let genre = track.genre, !genre.isEmpty { Label(genre, systemImage: "music.note") }
                            if let durationLabel { Label(durationLabel, systemImage: "clock") }
                            if let sharing = track.sharing { Label(sharing.capitalized, systemImage: sharing == "private" ? "lock" : "globe") }
                        }
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                        if let createdAt = track.createdAt {
                            Text("Added \(createdAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let description = track.trackDescription, !description.isEmpty {
                    Text(description).font(.system(size: 12)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text("No track description.").font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                }
                HStack {
                    Button("Play") { onPlay(); dismiss() }.buttonStyle(.borderedProminent)
                    Button("Add to queue") { onQueue(); dismiss() }.buttonStyle(.bordered)
                    Button("Create SoundHub song…") { onImport(); dismiss() }
                        .buttonStyle(.bordered)
                        .disabled(!canImportToSoundHub || !track.isPubliclyShareable)
                    if let permalink = track.permalinkURL, let url = URL(string: permalink) {
                        Link("Open on SoundCloud", destination: url).buttonStyle(.bordered)
                    }
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(.plain)
                }
                Text("SoundCloud track · Open original on SoundCloud for the full experience.")
                    .font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
                if !track.isPubliclyShareable {
                    Label(track.sharing?.lowercased() == "private"
                          ? "Private tracks cannot be linked into a shared SoundHub song."
                          : "This track's visibility isn't confirmed as public.",
                          systemImage: "lock.fill")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                } else if !canImportToSoundHub {
                    Label("Configure a SoundHub server in Profile to import this track.", systemImage: "info.circle")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                }
            }
            .padding(24)
        }
        .frame(width: 560, height: 390)
        .background(SoundHubPalette.background)
        .foregroundStyle(.white)
    }
}

private struct SoundCloudNewPlaylistSheet: View {
    let onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New playlist").font(.system(size: 20, weight: .bold, design: .rounded))
            TextField("Playlist name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                Button("Create") { onCreate(name); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22).frame(width: 360).background(SoundHubPalette.background).foregroundStyle(.white)
    }
}

private struct SoundCloudRenamePlaylistSheet: View {
    let playlist: SoundCloudLocalPlaylist
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(playlist: SoundCloudLocalPlaylist, onSave: @escaping (String) -> Void) {
        self.playlist = playlist
        self.onSave = onSave
        _name = State(initialValue: playlist.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename playlist").font(.system(size: 20, weight: .bold, design: .rounded))
            TextField("Playlist name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                Button("Save") { onSave(name); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22).frame(width: 360).background(SoundHubPalette.background).foregroundStyle(.white)
    }
}

private struct SoundCloudUploadSheet: View {
    private struct Draft: Codable {
        var title = ""
        var artist = ""
        var description = ""
        var genre = ""
        var isPublic = true
    }

    private static let draftStorageKey = "SoundHub.SoundCloudUploadDraft"

    @EnvironmentObject private var account: SoundCloudAccountModel
    @Environment(\.dismiss) private var dismiss
    @State private var audioURL: URL?
    @State private var artworkURL: URL?
    @State private var title = ""
    @State private var artist = ""
    @State private var description = ""
    @State private var genre = ""
    @State private var isPublic = true
    @State private var showingFilePicker = false
    @State private var showingArtworkPicker = false
    @State private var uploadError: String?
    @State private var isUploading = false
    @State private var isCancellingUpload = false
    @State private var uploadTask: Task<Void, Never>?
    @State private var isReviewingUpload = false
    @State private var hasLoadedDraft = false
    @State private var draftNotice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Upload to SoundCloud").font(.system(size: 21, weight: .bold, design: .rounded))
            if let draftNotice {
                HStack(spacing: 8) {
                    Label(draftNotice, systemImage: "checkmark.circle")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                    Spacer(minLength: 0)
                    Button("Clear draft", action: clearDraft)
                        .buttonStyle(.plain).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(SoundHubPalette.accent).disabled(isUploading)
                }
            }
            if isReviewingUpload {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Review before uploading").font(.system(size: 13, weight: .semibold))
                    reviewRow("Audio file", value: audioURL?.lastPathComponent ?? "No file selected", symbol: "waveform")
                    reviewRow("Cover art", value: artworkURL?.lastPathComponent ?? "SoundCloud default", symbol: "photo")
                    reviewRow("Title", value: title.trimmingCharacters(in: .whitespacesAndNewlines), symbol: "textformat")
                    reviewRow("Artist", value: artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not set" : artist, symbol: "person")
                    reviewRow("Genre", value: genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not set" : genre, symbol: "music.note.list")
                    reviewRow("Visibility", value: isPublic ? "Public" : "Private", symbol: isPublic ? "globe" : "lock")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 10))
            } else {
                HStack {
                    Button("Choose audio file") { showingFilePicker = true }.buttonStyle(.bordered)
                    Text(audioURL?.lastPathComponent ?? "No file selected")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                }
                HStack(spacing: 10) {
                    Button("Choose cover art") { showingArtworkPicker = true }.buttonStyle(.bordered)
                    Text(artworkURL?.lastPathComponent ?? "Optional · JPG or PNG, up to 2 MB")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                    if artworkURL != nil {
                        Button("Remove") { artworkURL = nil }.buttonStyle(.plain)
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(SoundHubPalette.accent)
                    }
                }
                TextField("Track title", text: $title).textFieldStyle(.roundedBorder)
                TextField("Artist (optional)", text: $artist).textFieldStyle(.roundedBorder)
                TextField("Genre (optional)", text: $genre).textFieldStyle(.roundedBorder)
                Text("Description").font(.system(size: 11, weight: .semibold))
                TextEditor(text: $description).frame(minHeight: 95).padding(5)
                    .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 8))
                Toggle("Make this track public", isOn: $isPublic)
            }
            if isReviewingUpload, let progress = account.uploadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progress)
                    Text("Uploading… \(Int(progress * 100))%")
                        .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted)
                }
            }
            if let uploadError { Text(uploadError).font(.system(size: 10)).foregroundStyle(.red) }
            HStack {
                Spacer()
                if isReviewingUpload {
                    Button("Back to edit") {
                        guard !isUploading else { return }
                        isReviewingUpload = false
                    }
                    .buttonStyle(.bordered).disabled(isUploading)
                    if isUploading {
                        Button(isCancellingUpload ? "Cancelling…" : "Cancel upload") {
                            guard !isCancellingUpload else { return }
                            isCancellingUpload = true
                            uploadTask?.cancel()
                        }
                        .buttonStyle(.bordered).disabled(isCancellingUpload)
                    }
                    Button {
                        guard let audioURL, !isUploading else { return }
                        isUploading = true
                        isCancellingUpload = false
                        uploadError = nil
                        uploadTask = Task { @MainActor in
                            defer {
                                isUploading = false
                                isCancellingUpload = false
                                uploadTask = nil
                            }
                            do {
                                _ = try await account.uploadTrack(
                                    fileURL: audioURL,
                                    title: title,
                                    artist: artist.isEmpty ? nil : artist,
                                    description: description.isEmpty ? nil : description,
                                    genre: genre.isEmpty ? nil : genre,
                                    isPublic: isPublic,
                                    artworkURL: artworkURL
                                )
                                clearDraft()
                                dismiss()
                            } catch {
                                if Task.isCancelled || Self.isCancellation(error) {
                                    uploadError = nil
                                    draftNotice = "Upload canceled · draft saved; you can retry"
                                } else {
                                    uploadError = error.localizedDescription
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if isUploading { ProgressView().controlSize(.small) }
                            Text(isUploading ? "Uploading…" : "Upload now")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(audioURL == nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isUploading)
                } else {
                    Button("Cancel") { dismiss() }.buttonStyle(.bordered).disabled(isUploading)
                    Button("Review upload") {
                        uploadError = nil
                        isReviewingUpload = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(audioURL == nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isUploading)
                }
            }
        }
        .padding(22).frame(width: 500).background(SoundHubPalette.background).foregroundStyle(.white)
        .onAppear(perform: restoreDraft)
        .onChange(of: title) { _ in saveDraft() }
        .onChange(of: artist) { _ in saveDraft() }
        .onChange(of: description) { _ in saveDraft() }
        .onChange(of: genre) { _ in saveDraft() }
        .onChange(of: isPublic) { _ in saveDraft() }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            audioURL = url
            if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
        }
        .fileImporter(isPresented: $showingArtworkPicker, allowedContentTypes: [.jpeg, .png], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            artworkURL = url
        }
    }

    private func reviewRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(SoundHubPalette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(SoundHubPalette.muted)
                Text(value.isEmpty ? "Not set" : value).font(.system(size: 11)).textSelection(.enabled)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    private var hasDraftContent: Bool {
        !title.isEmpty || !artist.isEmpty || !description.isEmpty || !genre.isEmpty || !isPublic
    }

    private func restoreDraft() {
        guard !hasLoadedDraft else { return }
        hasLoadedDraft = true
        guard let data = UserDefaults.standard.data(forKey: Self.draftStorageKey),
              let draft = try? JSONDecoder().decode(Draft.self, from: data) else { return }
        title = draft.title
        artist = draft.artist
        description = draft.description
        genre = draft.genre
        isPublic = draft.isPublic
        draftNotice = "Draft restored · reselect the audio file"
    }

    private func saveDraft() {
        guard hasLoadedDraft else { return }
        guard hasDraftContent else {
            UserDefaults.standard.removeObject(forKey: Self.draftStorageKey)
            draftNotice = nil
            return
        }
        let draft = Draft(title: title, artist: artist, description: description,
                          genre: genre, isPublic: isPublic)
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: Self.draftStorageKey)
        draftNotice = "Draft saved on this Mac · reselect audio after reopening"
    }

    private func clearDraft() {
        UserDefaults.standard.removeObject(forKey: Self.draftStorageKey)
        title = ""
        artist = ""
        description = ""
        genre = ""
        isPublic = true
        audioURL = nil
        isReviewingUpload = false
        draftNotice = nil
    }
}

private struct SoundCloudTrackEditSheet: View {
    @EnvironmentObject private var account: SoundCloudAccountModel
    @Environment(\.dismiss) private var dismiss
    let track: SoundCloudLibraryTrack
    @State private var title: String
    @State private var artist: String
    @State private var description: String
    @State private var genre: String
    @State private var isPublic: Bool
    @State private var isSaving = false
    @State private var saveError: String?

    init(track: SoundCloudLibraryTrack) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist ?? track.user?.username ?? "")
        _description = State(initialValue: track.trackDescription ?? "")
        _genre = State(initialValue: track.genre ?? "")
        _isPublic = State(initialValue: track.sharing?.lowercased() != "private")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Edit track details").font(.system(size: 20, weight: .bold, design: .rounded))
            TextField("Track title", text: $title).textFieldStyle(.roundedBorder)
            TextField("Artist", text: $artist).textFieldStyle(.roundedBorder)
            TextField("Genre", text: $genre).textFieldStyle(.roundedBorder)
            TextEditor(text: $description).frame(minHeight: 100).padding(5)
                .background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 8))
            Toggle("Public", isOn: $isPublic)
            if let saveError { Text(saveError).font(.system(size: 10)).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).disabled(isSaving)
                Button {
                    isSaving = true
                    saveError = nil
                    Task {
                        do {
                            _ = try await account.updateTrackMetadata(
                                track: track, title: title, artist: artist, description: description,
                                genre: genre, isPublic: isPublic
                            )
                            dismiss()
                        } catch {
                            saveError = error.localizedDescription
                        }
                        isSaving = false
                    }
                } label: {
                    HStack(spacing: 7) {
                        if isSaving { ProgressView().controlSize(.small) }
                        Text(isSaving ? "Saving…" : "Save changes")
                    }
                }
                .buttonStyle(.borderedProminent).disabled(isSaving)
            }
        }
        .padding(22).frame(width: 500).background(SoundHubPalette.background).foregroundStyle(.white)
    }
}

private struct SoundHubSignInView: View {
    @EnvironmentObject private var model: SoundHubViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var displayName = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var email = ""
    @State private var isSignUp = false
    @State private var isSubmitting = false
    @State private var authError: String?

    private var validRemoteCredentials: Bool {
        displayName.range(of: "^[A-Za-z0-9_]{1,20}$", options: .regularExpression) != nil &&
        (8...64).contains(password.count) &&
        (!isSignUp || password == confirmPassword)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(isSignUp ? "Create account" : "Sign in")
                .font(.system(size: 22, weight: .bold, design: .rounded))
            Picker("Account action", selection: $isSignUp) {
                Text("Sign in").tag(false)
                Text("Create account").tag(true)
            }.pickerStyle(.segmented)
            TextField("Username", text: $displayName).textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
            if isSignUp {
                SecureField("Confirm password", text: $confirmPassword).textFieldStyle(.roundedBorder)
                TextField("Email (optional)", text: $email).textFieldStyle(.roundedBorder)
                if !confirmPassword.isEmpty && password != confirmPassword {
                    Text("Passwords do not match.").font(.system(size: 10)).foregroundStyle(.red)
                }
            }
            Text("Signs you in to your SoundHub member account so your MyHub activity can sync.")
                .font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).fixedSize(horizontal: false, vertical: true)
            if let authError {
                Text(authError).font(.system(size: 10)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                Button {
                    guard !isSubmitting else { return }
                    guard validRemoteCredentials else {
                        authError = isSignUp && password != confirmPassword
                            ? "Passwords do not match."
                            : "Use a 1–20 character username and an 8–64 character password."
                        return
                    }
                    isSubmitting = true
                    authError = nil
                    Task {
                        do {
                            try await model.authenticateRemotely(username: displayName, password: password,
                                                                 email: email.isEmpty ? nil : email,
                                                                 createAccount: isSignUp)
                            dismiss()
                        } catch {
                            authError = error.localizedDescription
                        }
                        isSubmitting = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isSubmitting { ProgressView().controlSize(.small) }
                        Text(isSubmitting ? "Connecting…" : (isSignUp ? "Create account" : "Sign in"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSubmitting || !validRemoteCredentials)
            }
        }
        .padding(24).frame(width: 400).background(SoundHubPalette.background)
    }
}

private struct SongCard: View {
    let song: Song
    let shareURL: URL?
    let isSelected: Bool
    let isFavorite: Bool
    let vote: Int
    let action: () -> Void
    let onPlay: () -> Void
    let onPreview: () -> Void
    let onFavorite: () -> Void
    let onVote: (Int) -> Void
    let onBranch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [song.color.opacity(0.9), song.color.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "waveform.path").font(.system(size: 29, weight: .light)).foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text("SOUNDHUB SONG").font(.system(size: 8, weight: .bold)).tracking(1.2).padding(8)
                }.frame(height: 100).clipShape(RoundedRectangle(cornerRadius: 10))
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("\(song.creator) · \(song.genre)").font(.system(size: 10)).foregroundStyle(SoundHubPalette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 4) {
                        Label("\(song.branches)", systemImage: "arrow.branch")
                        Label("\(song.likes)", systemImage: "heart")
                    }.font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
                }
            }
            .padding(11).background(SoundHubPalette.panel, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(isSelected ? SoundHubPalette.accent.opacity(0.65) : .clear, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(action: action) {
                    Label("Open song tree", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Button(action: onPlay) {
                    Label("Play song", systemImage: "play.fill")
                }
                .disabled(!song.canPlay)
                Button(action: onPreview) {
                    Label("Preview 30 seconds", systemImage: "waveform")
                }
                .disabled(!song.canPlay)
                .accessibilityLabel("Preview 30 seconds of \(song.title)")
                Button(action: onFavorite) {
                    Label(isFavorite ? "Remove from favorites" : "Add to favorites",
                          systemImage: isFavorite ? "star.slash" : "star")
                }
                Button(action: onBranch) {
                    Label("Create a branch", systemImage: "arrow.branch")
                }
                Divider()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        shareURL?.absoluteString ?? "\(song.title) by \(song.creator)",
                        forType: .string
                    )
                } label: {
                    Label(shareURL == nil ? "Copy song details" : "Copy song link",
                          systemImage: "doc.on.doc")
                }
            }
            HStack(spacing: 8) {
                Button(action: onPlay) { Image(systemName: "play.fill").frame(minWidth: 28, minHeight: 28) }
                    .help("Play song").accessibilityLabel("Play \(song.title)")
                Button(action: onFavorite) {
                    Label(isFavorite ? "Saved" : "Favorite", systemImage: isFavorite ? "star.fill" : "star")
                }
                .help(isFavorite ? "Remove from favorites" : "Add to favorites")
                .accessibilityLabel(isFavorite ? "Remove \(song.title) from favorites" : "Add \(song.title) to favorites")
                .accessibilityValue(isFavorite ? "Favorited" : "Not favorited")
                Button { onVote(1) } label: {
                    Label("\(song.likes)", systemImage: vote == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .frame(minWidth: 28, minHeight: 28)
                }.help("Upvote").accessibilityLabel("Upvote \(song.title), \(song.likes) likes")
                Button { onVote(-1) } label: {
                    Image(systemName: vote == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .frame(minWidth: 28, minHeight: 28)
                }
                .help("Downvote")
                .accessibilityLabel(vote == -1 ? "Remove downvote from \(song.title)" : "Downvote \(song.title)")
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up").frame(minWidth: 28, minHeight: 28)
                    }.help("Share song").accessibilityLabel("Share \(song.title)")
                } else {
                    ShareLink(item: "SoundHub track: \(song.title) by \(song.creator)") {
                        Image(systemName: "square.and.arrow.up").frame(minWidth: 28, minHeight: 28)
                    }.help("Share song").accessibilityLabel("Share \(song.title)")
                }
                Spacer(minLength: 0)
                Button(action: onBranch) { Image(systemName: "arrow.branch").frame(minWidth: 28, minHeight: 28) }
                    .help("Create a branch").accessibilityLabel("Create a branch from \(song.title)")
            }
            .font(.system(size: 9, weight: .medium)).buttonStyle(.plain).foregroundStyle(SoundHubPalette.muted)
            .padding(.horizontal, 3)
        }
    }
}

private struct SongRow: View {
    let song: Song

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(song.color.opacity(0.75))
                Image(systemName: "waveform").foregroundStyle(.white.opacity(0.9))
            }.frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                Text("\(song.creator) · \(song.genre)").font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
            }
            Spacer()
            HStack(spacing: 9) {
                Label("\(song.likes)", systemImage: "heart")
                Label("\(song.branches)", systemImage: "arrow.branch")
            }.font(.system(size: 9)).foregroundStyle(SoundHubPalette.muted)
        }.padding(8).background(SoundHubPalette.panel.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor
private final class SoundHubPlaybackModel: ObservableObject {
    @Published private(set) var currentSongID: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var volume: Double = 1

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    func toggle(song: Song, resolvedURL: URL? = nil) {
        if currentSongID == song.id, let player {
            if isPlaying {
                player.pause()
                isPlaying = false
                statusMessage = "Paused"
            } else {
                player.play()
                isPlaying = true
                statusMessage = "Playing"
            }
            return
        }

        guard let url = resolvedURL ?? song.mediaURL,
              ["https", "file"].contains(url.scheme?.lowercased() ?? ""),
              url.scheme?.lowercased() == "file" || url.host != nil else {
            statusMessage = "No supported audio URL"
            return
        }

        removeObservers()
        player?.pause()
        let newPlayer = AVPlayer(url: url)
        player = newPlayer
        currentSongID = song.id
        currentTime = 0
        duration = 0
        newPlayer.volume = Float(volume)
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self, weak newPlayer] time in
            let elapsed = time.seconds
            let itemDuration = newPlayer?.currentItem?.duration.seconds ?? 0
            let itemFailed = newPlayer?.currentItem?.status == .failed
            Task { @MainActor [weak self] in
                guard let self else { return }
                if elapsed.isFinite { self.currentTime = max(0, elapsed) }
                if itemDuration.isFinite && itemDuration > 0 { self.duration = itemDuration }
                if itemFailed {
                    self.isPlaying = false
                    self.statusMessage = "Could not play this audio file."
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: newPlayer.currentItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = false
                self.statusMessage = "Finished"
            }
        }
        newPlayer.play()
        isPlaying = true
        statusMessage = "Playing"
    }

    func setStatusMessage(_ message: String?) {
        statusMessage = message
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, duration > 0 else { return }
        player?.seek(to: CMTime(seconds: min(max(0, seconds), duration), preferredTimescale: 600))
    }

    func setVolume(_ value: Double) {
        volume = min(max(0, value), 1)
        player?.volume = Float(volume)
    }

    func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let totalSeconds = Int(seconds)
        return "\(totalSeconds / 60):\(String(format: "%02d", totalSeconds % 60))"
    }

    func stop() {
        removeObservers()
        player?.pause()
        player = nil
        currentSongID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        statusMessage = nil
    }

    private func removeObservers() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
    }
}

private struct SoundHubNowPlayingView: View {
    let song: Song?
    let soundCloudTrack: SoundCloudPlayableTrack?
    @ObservedObject var playback: SoundHubPlaybackModel
    @ObservedObject var soundCloudPlayback: SoundCloudPlaybackController
    let onPrevious: () -> Void
    let onNext: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var isSoundCloud: Bool { soundCloudTrack != nil }
    private var title: String { soundCloudTrack?.title ?? song?.title ?? "Nothing playing" }
    private var artist: String { soundCloudTrack?.artist ?? song?.creator ?? "SoundHub" }
    private var isPlaying: Bool { isSoundCloud ? soundCloudPlayback.isPlaying : playback.isPlaying }
    private var currentTime: Double { isSoundCloud ? soundCloudPlayback.currentTime : playback.currentTime }
    private var duration: Double { isSoundCloud ? soundCloudPlayback.duration : playback.duration }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [song?.color.opacity(0.42) ?? SoundHubPalette.raised,
                         SoundHubPalette.background, SoundHubPalette.background],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 24) {
                HStack {
                    Label("NOW PLAYING", systemImage: "waveform")
                        .font(.system(size: 10, weight: .bold)).tracking(1.2)
                        .foregroundStyle(SoundHubPalette.muted)
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(.bordered).keyboardShortcut(.escape)
                }
                Spacer(minLength: 0)
                artwork
                    .frame(width: 260, height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
                VStack(spacing: 7) {
                    Text(title).font(.system(size: 25, weight: .bold, design: .rounded))
                        .lineLimit(2).multilineTextAlignment(.center)
                    Text(artist).font(.system(size: 15)).foregroundStyle(SoundHubPalette.muted)
                    if let song, !song.genre.isEmpty {
                        Text(song.genre.uppercased()).font(.system(size: 10, weight: .semibold))
                            .tracking(1).foregroundStyle(SoundHubPalette.accent)
                    }
                }
                .frame(maxWidth: 460)
                if duration > 0 {
                    VStack(spacing: 6) {
                        Slider(value: Binding(
                            get: { currentTime },
                            set: { isSoundCloud ? soundCloudPlayback.seek(to: $0) : playback.seek(to: $0) }
                        ), in: 0...max(duration, 0.1))
                        HStack {
                            Text(timeString(currentTime))
                            Spacer()
                            Text(timeString(duration))
                        }
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(SoundHubPalette.muted)
                    }
                    .frame(maxWidth: 460)
                }
                HStack(spacing: 32) {
                    Button(action: onPrevious) {
                        Image(systemName: "backward.end.fill").font(.system(size: 20))
                    }
                    .help("Previous track")
                    Button {
                        if isSoundCloud { soundCloudPlayback.togglePlayPause() }
                        else if let song { playback.toggle(song: song) }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 25, weight: .semibold))
                            .frame(width: 64, height: 64)
                            .background(SoundHubPalette.accent, in: Circle())
                            .foregroundStyle(SoundHubPalette.background)
                    }
                    .keyboardShortcut(.space, modifiers: [])
                    .help(isPlaying ? "Pause" : "Play")
                    Button(action: onNext) {
                        Image(systemName: "forward.end.fill").font(.system(size: 20))
                    }
                    .help("Next track")
                }
                .buttonStyle(.plain)
                if let sourceURL = soundCloudTrack?.sourceURL {
                    Link("Open on SoundCloud", destination: sourceURL)
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(SoundHubPalette.accent)
                } else if let description = song?.description, !description.isEmpty {
                    Text(description).font(.system(size: 11)).foregroundStyle(SoundHubPalette.muted)
                        .lineLimit(3).multilineTextAlignment(.center).frame(maxWidth: 460)
                }
                Spacer(minLength: 0)
            }
            .padding(28)
        }
        .background(SoundHubPalette.background)
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var artwork: some View {
        if let soundCloudTrack {
            AsyncImage(url: soundCloudTrack.artworkURL) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18).fill(SoundHubPalette.panel)
                        Image(systemName: "waveform.path").font(.system(size: 72, weight: .light))
                            .foregroundStyle(SoundHubPalette.accent)
                    }
                }
            }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(LinearGradient(colors: [song?.color ?? SoundHubPalette.panel,
                                                  SoundHubPalette.panel],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "waveform.path").font(.system(size: 72, weight: .light))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}
