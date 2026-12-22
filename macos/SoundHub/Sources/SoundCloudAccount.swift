import AppKit
import Combine
import CryptoKit
import Foundation
import Security
import Darwin

struct SoundCloudLibraryTrack: Codable, Identifiable, Hashable {
    struct User: Codable, Hashable { let username: String? }

    let id: String
    let urn: String?
    let title: String
    let artist: String?
    let permalinkURL: String?
    let artworkURL: String?
    let genre: String?
    let duration: Int?
    let trackDescription: String?
    let createdAt: Date?
    let sharing: String?
    let user: User?

    var isPubliclyShareable: Bool { sharing?.lowercased() == "public" }

    private enum CodingKeys: String, CodingKey {
        case id, urn, title, genre, duration, user, sharing
        case artist = "metadata_artist"
        case permalinkURL = "permalink_url"
        case artworkURL = "artwork_url"
        case trackDescription = "description"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let stringID = try? values.decode(String.self, forKey: .id) {
            id = stringID
        } else {
            id = String(try values.decode(Int64.self, forKey: .id))
        }
        urn = try values.decodeIfPresent(String.self, forKey: .urn)
        title = try values.decode(String.self, forKey: .title)
        artist = try values.decodeIfPresent(String.self, forKey: .artist)
        permalinkURL = try values.decodeIfPresent(String.self, forKey: .permalinkURL)
        artworkURL = try values.decodeIfPresent(String.self, forKey: .artworkURL)
        genre = try values.decodeIfPresent(String.self, forKey: .genre)
        duration = try values.decodeIfPresent(Int.self, forKey: .duration)
        trackDescription = try values.decodeIfPresent(String.self, forKey: .trackDescription)
        sharing = try values.decodeIfPresent(String.self, forKey: .sharing)
        if let createdAtText = try values.decodeIfPresent(String.self, forKey: .createdAt) {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let standard = ISO8601DateFormatter()
            createdAt = fractional.date(from: createdAtText) ?? standard.date(from: createdAtText)
        } else {
            createdAt = nil
        }
        user = try values.decodeIfPresent(User.self, forKey: .user)
    }
}

@MainActor
final class SoundCloudAccountModel: ObservableObject {
    static let redirectURI = "http://127.0.0.1:49832/callback"

    @Published var clientID = UserDefaults.standard.string(forKey: "SoundCloudClientID") ?? ""
    @Published private(set) var username = UserDefaults.standard.string(forKey: "SoundCloudUsername")
    @Published private(set) var avatarURL = UserDefaults.standard.string(forKey: "SoundCloudAvatarURL")
    @Published private(set) var tracks: [SoundCloudLibraryTrack] = []
    @Published private(set) var likedTracks: [SoundCloudLibraryTrack] = []
    @Published private(set) var searchResults: [SoundCloudLibraryTrack] = []
    @Published private(set) var recentlyPlayedTracks: [SoundCloudLibraryTrack] = []
    @Published private(set) var isConnected = false
    @Published private(set) var needsSignIn = false
    @Published private(set) var isAutoLoginEnabled = false
    @Published private(set) var shouldAskAutoLogin = false
    @Published private(set) var isBusy = false
    @Published private(set) var uploadProgress: Double?
    @Published private(set) var statusMessage = "Connect SoundCloud to view your uploads."
    @Published private(set) var errorMessage: String?

    private let keychainService = "org.soundhub.mac.soundcloud"
    private let secretAccount = "client-secret"
    private let tokenAccount = "user-tokens"
    private var tokens: StoredTokens?
    private var nextTracksURL: URL?
    private var nextLikedTracksURL: URL?
    private var nextSearchURL: URL?
    private var activeSearchQuery = ""

    private static let uploadsCacheKey = "SoundCloudUploadsCache"
    private static let likedTracksCacheKey = "SoundCloudLikedTracksCache"
    private static let recentTracksCacheKey = "SoundCloudRecentTracksCache"

    init() {
        tracks = Self.cachedTracks(forKey: Self.uploadsCacheKey)
        likedTracks = Self.cachedTracks(forKey: Self.likedTracksCacheKey)
        recentlyPlayedTracks = Self.cachedTracks(forKey: Self.recentTracksCacheKey)
        if let savedPreference = UserDefaults.standard.object(forKey: "SoundCloudAutoLogin") as? Bool {
            isAutoLoginEnabled = savedPreference
            tokens = savedPreference ? keychainRead(StoredTokens.self, account: tokenAccount) : nil
            if !savedPreference { keychainDelete(account: tokenAccount) }
        } else {
            // Respect sessions created by older app builds and ask their owner
            // whether they want future launches to auto-login.
            tokens = keychainRead(StoredTokens.self, account: tokenAccount)
            isAutoLoginEnabled = false
            shouldAskAutoLogin = tokens != nil
        }
        isConnected = tokens != nil
        if isConnected {
            statusMessage = tracks.isEmpty ? "Connected to SoundCloud." : "Showing cached SoundCloud uploads."
        } else if !tracks.isEmpty {
            statusMessage = "Showing saved uploads. Connect SoundCloud to refresh."
        }
    }

    var hasSavedSecret: Bool { keychainRead(String.self, account: secretAccount) != nil }
    var hasMoreTracks: Bool { nextTracksURL != nil }
    var hasMoreLikedTracks: Bool { nextLikedTracksURL != nil }
    var hasMoreSearchResults: Bool { nextSearchURL != nil }

    /// Searches SoundCloud's public track catalog through the authenticated API.
    /// A generation token prevents a slower response to an old query replacing newer results.
    func searchTracks(query: String) async {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else {
            activeSearchQuery = ""
            searchResults = []
            nextSearchURL = nil
            return
        }
        guard isConnected, !isBusy else { return }
        let reset = activeSearchQuery != cleanQuery
        if reset {
            activeSearchQuery = cleanQuery
            searchResults = []
            nextSearchURL = nil
        }
        guard reset || nextSearchURL != nil else { return }
        let pageURL: URL
        if reset {
            var components = URLComponents(string: "https://api.soundcloud.com/tracks")!
            components.queryItems = [URLQueryItem(name: "q", value: cleanQuery),
                                     URLQueryItem(name: "limit", value: "50"),
                                     URLQueryItem(name: "linked_partitioning", value: "true")]
            guard let url = components.url else { return }
            pageURL = url
        } else if let nextSearchURL {
            pageURL = nextSearchURL
        } else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let token = try await validAccessToken()
            let page: SoundCloudTrackPage = try await request(pageURL, token: token)
            guard activeSearchQuery == cleanQuery else { return }
            var knownIDs = Set(reset ? [] : searchResults.map(\.id))
            if reset { searchResults = [] }
            searchResults.append(contentsOf: page.collection.filter { knownIDs.insert($0.id).inserted })
            nextSearchURL = Self.allowedNextTracksURL(page.nextHref, path: "/tracks")
        } catch {
            errorMessage = error.localizedDescription
            if Self.isAuthenticationFailure(error) { isConnected = false; needsSignIn = true }
        }
    }

    func loadMoreSearchResults() async { await searchTracks(query: activeSearchQuery) }

    /// Loads the authenticated user's SoundCloud likes. The endpoint is part of
    /// the official API; SoundCloud decides whether a given application token
    /// may access it, and errors are surfaced without falling back to another account.
    func loadLikedTracks(reset: Bool = true) async {
        guard isConnected, !isBusy else { return }
        if reset { nextLikedTracksURL = Self.tracksPageURL(path: "/me/likes/tracks") }
        guard let pageURL = nextLikedTracksURL else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let token = try await validAccessToken()
            let page: SoundCloudTrackPage = try await request(pageURL, token: token)
            if reset { likedTracks = [] }
            var knownIDs = Set(likedTracks.map(\.id))
            likedTracks.append(contentsOf: page.collection.filter { knownIDs.insert($0.id).inserted })
            nextLikedTracksURL = Self.allowedNextTracksURL(page.nextHref, path: "/me/likes/tracks")
            Self.cacheTracks(likedTracks, key: Self.likedTracksCacheKey)
        } catch {
            errorMessage = error.localizedDescription
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
        }
    }

    func loadMoreLikedTracks() async {
        await loadLikedTracks(reset: false)
    }

    /// Fetches SoundCloud's server-side recently played list (up to 25 tracks)
    /// and merges it with tracks played through SoundHub, keeping local plays first.
    func loadRecentlyPlayed() async {
        guard isConnected, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let token = try await validAccessToken()
            let url = Self.tracksPageURL(path: "/me/recently-played/tracks", limit: 25)
            let page: SoundCloudTrackPage = try await request(url, token: token)
            let serverIDs = Set(page.collection.map(\.id))
            let localOnly = recentlyPlayedTracks.filter { !serverIDs.contains($0.id) }
            recentlyPlayedTracks = Array((localOnly + page.collection).prefix(50))
            Self.cacheTracks(recentlyPlayedTracks, key: Self.recentTracksCacheKey)
        } catch {
            errorMessage = error.localizedDescription
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
        }
    }

    /// Records an in-app play locally. SoundCloud's API does not accept a
    /// client-side "play event" write; its own recently-played endpoint remains authoritative for site plays.
    func recordPlayedTrack(_ track: SoundCloudLibraryTrack) {
        recentlyPlayedTracks.removeAll { $0.id == track.id }
        recentlyPlayedTracks.insert(track, at: 0)
        recentlyPlayedTracks = Array(recentlyPlayedTracks.prefix(50))
        Self.cacheTracks(recentlyPlayedTracks, key: Self.recentTracksCacheKey)
    }

    /// Resolves a SoundCloud-owned stream URL directly from the authenticated
    /// account. The URL is restricted to SoundCloud streaming/CDN hosts before
    /// it is handed to AVPlayer.
    func playableURL(for track: SoundCloudLibraryTrack) async throws -> URL {
        let resourceID = track.urn ?? track.id
        guard !resourceID.isEmpty, resourceID.count <= 160,
              resourceID.range(of: "^[A-Za-z0-9:_-]+$", options: .regularExpression) != nil,
              let encodedID = resourceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let endpoint = URL(string: "https://api.soundcloud.com/tracks/\(encodedID)/streams") else {
            throw SoundCloudAccountError.playbackUnavailable("This track has no supported SoundCloud identifier.")
        }
        do {
            let token = try await validAccessToken()
            let streams: SoundCloudStreamLinks = try await request(endpoint, token: token)
            let candidates = [streams.hlsAAC160URL, streams.hlsAAC96URL, streams.previewMP3128URL]
            var lastResolutionError: Error?
            for candidate in candidates.compactMap({ $0 }) {
                if Self.isAllowedPlaybackURL(candidate) { return candidate }
                guard Self.isAuthenticatedStreamEndpoint(candidate) else { continue }
                do {
                    let resolvedURL = try await authenticatedStreamRedirect(from: candidate, token: token)
                    return resolvedURL
                } catch {
                    if Self.isAuthenticationFailure(error) { throw error }
                    lastResolutionError = error
                }
            }
            if let lastResolutionError { throw lastResolutionError }
            throw SoundCloudAccountError.playbackUnavailable("SoundCloud did not provide a playable stream for this track.")
        } catch {
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
            throw error
        }
    }

    func loadUploads() async {
        guard isConnected, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do { try await refreshLibrary(reset: true) }
        catch {
            errorMessage = error.localizedDescription
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
        }
    }

    /// Uploads an audio file directly to the authenticated SoundCloud account.
    /// The multipart body is written to a temporary file so large audio assets
    /// are not loaded into memory all at once.
    func uploadTrack(fileURL: URL, title: String, artist: String?, description: String?,
                     genre: String?, isPublic: Bool, artworkURL: URL? = nil) async throws -> SoundCloudLibraryTrack {
        guard isConnected else { throw SoundCloudAccountError.notConnected }
        if let artworkURL {
            guard artworkURL.isFileURL,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: artworkURL.path),
                  let size = attributes[.size] as? NSNumber, size.int64Value > 0,
                  size.int64Value <= 2 * 1024 * 1024,
                  Self.artworkMIMEType(for: artworkURL.pathExtension) != nil else {
                throw SoundCloudAccountError.invalidUpload("Choose a JPG or PNG cover image under 2 MB.")
            }
        }
        guard !isBusy else { throw SoundCloudAccountError.busy }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.count <= 100 else {
            throw SoundCloudAccountError.invalidUpload("Enter a title between 1 and 100 characters.")
        }
        guard fileURL.isFileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = attributes[.size] as? NSNumber,
              fileSize.int64Value > 0,
              fileSize.int64Value <= 4 * 1024 * 1024 * 1024,
              let mimeType = Self.audioMIMEType(for: fileURL.pathExtension) else {
            throw SoundCloudAccountError.invalidUpload("Choose a supported audio file under 4 GB (MP3, WAV, AIFF, FLAC, OGG, AAC, AMR, or WMA).")
        }
        guard isConnected else { throw SoundCloudAccountError.notConnected }

        isBusy = true
        uploadProgress = 0
        errorMessage = nil
        statusMessage = "Preparing SoundCloud upload…"
        defer {
            isBusy = false
            uploadProgress = nil
        }

        let didStartAccess = fileURL.startAccessingSecurityScopedResource()
        defer { if didStartAccess { fileURL.stopAccessingSecurityScopedResource() } }
        let didStartArtworkAccess = artworkURL?.startAccessingSecurityScopedResource() ?? false
        defer { if didStartArtworkAccess { artworkURL?.stopAccessingSecurityScopedResource() } }

        let fields = Self.uploadFields(title: cleanTitle,
                                       artist: artist?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       description: description,
                                       genre: genre,
                                       sharing: isPublic ? "public" : "private")
        let preparationTask = Task.detached(priority: .userInitiated) {
            try Self.makeMultipartBody(sourceURL: fileURL, mimeType: mimeType, fields: fields, artworkURL: artworkURL)
        }
        let bodyFileURL: URL
        let contentType: String
        do {
            (bodyFileURL, contentType) = try await withTaskCancellationHandler {
                try await preparationTask.value
            } onCancel: {
                preparationTask.cancel()
            }
        } catch {
            if Self.isUploadCancellation(error) {
                errorMessage = nil
                statusMessage = "Upload canceled. Your draft is saved."
            }
            throw error
        }
        defer { try? FileManager.default.removeItem(at: bodyFileURL) }

        do {
            try Task.checkCancellation()
            let token = try await validAccessToken()
            var request = URLRequest(url: URL(string: "https://api.soundcloud.com/tracks")!)
            request.httpMethod = "POST"
            request.setValue("OAuth \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            let (data, response) = try await Self.uploadFile(request: request, fileURL: bodyFileURL) { [weak self] fraction in
                DispatchQueue.main.async { self?.uploadProgress = fraction }
            }
            guard let http = response as? HTTPURLResponse else {
                throw SoundCloudAccountError.uploadFailed("SoundCloud returned an invalid upload response.")
            }
            try Self.validateHTTP(http, body: data)
            let uploaded = try JSONDecoder().decode(SoundCloudLibraryTrack.self, from: data)
            tracks.removeAll { $0.id == uploaded.id }
            tracks.insert(uploaded, at: 0)
            Self.cacheTracks(tracks, key: Self.uploadsCacheKey)
            statusMessage = "Uploaded \(uploaded.title) to SoundCloud. It may take a moment to finish processing."
            uploadProgress = 1
            return uploaded
        } catch {
            if Self.isUploadCancellation(error) {
                errorMessage = nil
                statusMessage = "Upload canceled. Your draft is saved."
                throw error
            }
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
            errorMessage = error.localizedDescription
            statusMessage = "SoundCloud upload failed."
            throw error
        }
    }

    /// Edits only the supplied fields on an existing SoundCloud track.
    /// Pass an empty description to clear it; nil leaves a field unchanged.
    func updateTrackMetadata(track: SoundCloudLibraryTrack, title: String? = nil,
                             artist: String? = nil, description: String? = nil,
                             genre: String? = nil, isPublic: Bool? = nil) async throws -> SoundCloudLibraryTrack {
        guard isConnected else { throw SoundCloudAccountError.notConnected }
        guard !isBusy else { throw SoundCloudAccountError.busy }
        let resourceID = track.urn ?? track.id
        guard !resourceID.isEmpty, resourceID.count <= 160,
              resourceID.range(of: "^[A-Za-z0-9:_-]+$", options: .regularExpression) != nil,
              let encodedID = resourceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.soundcloud.com/tracks/\(encodedID)") else {
            throw SoundCloudAccountError.invalidUpload("This track has an invalid SoundCloud ID.")
        }

        var values: [String: String] = [:]
        if let title {
            let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.count <= 100 else {
                throw SoundCloudAccountError.invalidUpload("Track titles must contain 1–100 characters.")
            }
            values["title"] = value
        }
        if let artist { values["metadata_artist"] = artist }
        if let description { values["description"] = description }
        if let genre { values["genre"] = genre }
        if let isPublic { values["sharing"] = isPublic ? "public" : "private" }
        guard !values.isEmpty else { return track }

        isBusy = true
        errorMessage = nil
        statusMessage = "Updating SoundCloud track…"
        defer { isBusy = false }
        do {
            let token = try await validAccessToken()
            var request = URLRequest(url: url)
            request.httpMethod = "PUT"
            request.setValue("OAuth \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["track": values])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw SoundCloudAccountError.requestFailed("SoundCloud returned an invalid track update response.")
            }
            try Self.validateHTTP(http, body: data)
            let updated = try JSONDecoder().decode(SoundCloudLibraryTrack.self, from: data)
            replaceTrack(updated)
            statusMessage = "Updated \(updated.title) on SoundCloud."
            return updated
        } catch {
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
            errorMessage = error.localizedDescription
            statusMessage = "SoundCloud track update failed."
            throw error
        }
    }

    @discardableResult
    func saveCredentials(clientID: String, clientSecret: String) -> Bool {
        let cleanID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !cleanID.contains(where: \.isNewline),
              !clientSecret.isEmpty || hasSavedSecret else {
            errorMessage = "Enter the SoundCloud Client ID and Client Secret."
            return false
        }
        if !clientSecret.isEmpty {
            guard keychainWrite(clientSecret, account: secretAccount) else {
                errorMessage = "macOS Keychain couldn't save the Client Secret."
                return false
            }
        }
        self.clientID = cleanID
        UserDefaults.standard.set(cleanID, forKey: "SoundCloudClientID")
        errorMessage = nil
        statusMessage = "Credentials saved securely on this Mac."
        return true
    }

    func connect() async {
        guard !isBusy else { return }
        if needsSignIn { clearLocalSession() }
        guard !clientID.isEmpty, let secret = keychainRead(String.self, account: secretAccount) else {
            errorMessage = "Save your SoundCloud Client ID and Client Secret first."
            return
        }
        clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(clientID, forKey: "SoundCloudClientID")
        isBusy = true
        errorMessage = nil
        statusMessage = "Waiting for SoundCloud authorization…"
        defer { isBusy = false }

        do {
            let verifier = Self.randomToken(byteCount: 48)
            let state = Self.randomToken(byteCount: 24)
            let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            var authorization = URLComponents(string: "https://secure.soundcloud.com/authorize")!
            authorization.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "state", value: state)
            ]
            guard let authorizationURL = authorization.url else { throw SoundCloudAccountError.invalidURL }
            let callback = try await SoundCloudCallbackServer().waitForCallback(opening: authorizationURL)
            guard callback.queryItems?.first(where: { $0.name == "state" })?.value == state else {
                throw SoundCloudAccountError.invalidState
            }
            if let failure = callback.queryItems?.first(where: { $0.name == "error" })?.value {
                let detail = callback.queryItems?.first(where: { $0.name == "error_description" })?.value ?? failure
                throw SoundCloudAccountError.denied(detail)
            }
            guard let code = callback.queryItems?.first(where: { $0.name == "code" })?.value else {
                throw SoundCloudAccountError.missingCode
            }
            let response = try await exchangeToken([
                "grant_type": "authorization_code", "client_id": clientID,
                "client_secret": secret, "redirect_uri": Self.redirectURI,
                "code_verifier": verifier, "code": code
            ])
            try save(response, preservingRefreshToken: nil)
            try await refreshLibrary(reset: true)
            if !isAutoLoginEnabled { shouldAskAutoLogin = true }
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = "SoundCloud connection failed."
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
        }
    }

    func loadMore() async {
        guard !isBusy, nextTracksURL != nil else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do { try await refreshLibrary(reset: false) }
        catch {
            errorMessage = error.localizedDescription
            if Self.isAuthenticationFailure(error) {
                isConnected = false
                needsSignIn = true
            }
        }
    }

    func disconnect() async {
        if let accessToken = try? await validAccessToken() {
            var request = URLRequest(url: URL(string: "https://api.soundcloud.com/disconnect")!)
            request.httpMethod = "POST"
            request.setValue("OAuth \(accessToken)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: request)
        }
        keychainDelete(account: tokenAccount)
        tokens = nil
        tracks = []
        likedTracks = []
        recentlyPlayedTracks = []
        nextTracksURL = nil
        nextLikedTracksURL = nil
        username = nil
        avatarURL = nil
        isConnected = false
        needsSignIn = false
        isAutoLoginEnabled = false
        shouldAskAutoLogin = false
        UserDefaults.standard.set(false, forKey: "SoundCloudAutoLogin")
        UserDefaults.standard.removeObject(forKey: "SoundCloudUsername")
        UserDefaults.standard.removeObject(forKey: "SoundCloudAvatarURL")
        Self.clearCache(Self.uploadsCacheKey)
        Self.clearCache(Self.likedTracksCacheKey)
        Self.clearCache(Self.recentTracksCacheKey)
        statusMessage = "Disconnected from SoundCloud."
        errorMessage = nil
    }

    @discardableResult
    func setAutoLogin(_ enabled: Bool) -> Bool {
        if enabled {
            guard let tokens, keychainWrite(tokens, account: tokenAccount) else {
                errorMessage = "macOS Keychain couldn't save the SoundCloud session."
                return false
            }
        } else {
            keychainDelete(account: tokenAccount)
        }
        isAutoLoginEnabled = enabled
        shouldAskAutoLogin = false
        UserDefaults.standard.set(enabled, forKey: "SoundCloudAutoLogin")
        errorMessage = nil
        return true
    }

    private func refreshLibrary(reset: Bool) async throws {
        let token = try await validAccessToken()
        if reset {
            let profile: SoundCloudProfile = try await request(URL(string: "https://api.soundcloud.com/me")!, token: token)
            username = profile.username
            UserDefaults.standard.set(profile.username, forKey: "SoundCloudUsername")
            avatarURL = profile.avatarURL
            if let avatarURL = profile.avatarURL {
                UserDefaults.standard.set(avatarURL, forKey: "SoundCloudAvatarURL")
            } else {
                UserDefaults.standard.removeObject(forKey: "SoundCloudAvatarURL")
            }
            nextTracksURL = Self.tracksPageURL(path: "/me/tracks")
        }
        guard let pageURL = nextTracksURL else { return }
        let page: SoundCloudTrackPage = try await request(pageURL, token: token)
        if reset { tracks = [] }
        var knownIDs = Set(tracks.map(\.id))
        tracks.append(contentsOf: page.collection.filter { knownIDs.insert($0.id).inserted })
        nextTracksURL = Self.allowedNextTracksURL(page.nextHref)
        Self.cacheTracks(tracks, key: Self.uploadsCacheKey)
        isConnected = true
        statusMessage = "Loaded \(tracks.count) SoundCloud uploads."
    }

    private func replaceTrack(_ updated: SoundCloudLibraryTrack) {
        if let index = tracks.firstIndex(where: { $0.id == updated.id }) { tracks[index] = updated }
        if let index = likedTracks.firstIndex(where: { $0.id == updated.id }) { likedTracks[index] = updated }
        if let index = recentlyPlayedTracks.firstIndex(where: { $0.id == updated.id }) { recentlyPlayedTracks[index] = updated }
        Self.cacheTracks(tracks, key: Self.uploadsCacheKey)
        Self.cacheTracks(likedTracks, key: Self.likedTracksCacheKey)
        Self.cacheTracks(recentlyPlayedTracks, key: Self.recentTracksCacheKey)
    }

    private func validAccessToken() async throws -> String {
        guard let tokens else { throw SoundCloudAccountError.notConnected }
        if tokens.expiresAt.timeIntervalSinceNow > 60 { return tokens.accessToken }
        guard let secret = keychainRead(String.self, account: secretAccount) else {
            throw SoundCloudAccountError.missingSecret
        }
        let refreshed = try await exchangeToken([
            "grant_type": "refresh_token", "client_id": clientID,
            "client_secret": secret, "refresh_token": tokens.refreshToken
        ])
        try save(refreshed, preservingRefreshToken: tokens.refreshToken)
        guard let currentTokens = self.tokens else { throw SoundCloudAccountError.notConnected }
        return currentTokens.accessToken
    }

    private func exchangeToken(_ fields: [String: String]) async throws -> OAuthTokenResponse {
        var request = URLRequest(url: URL(string: "https://secure.soundcloud.com/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw SoundCloudAccountError.tokenExchangeFailed(Self.errorDescription(from: data))
        }
        return try JSONDecoder().decode(OAuthTokenResponse.self, from: data)
    }

    private func request<Response: Decodable>(_ url: URL, token: String) async throws -> Response {
        guard url.scheme == "https", url.host == "api.soundcloud.com" else {
            throw SoundCloudAccountError.invalidAPIURL
        }
        var request = URLRequest(url: url)
        request.setValue("OAuth \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw SoundCloudAccountError.libraryRequestFailed("SoundCloud returned an invalid HTTP response.")
        }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 {
                throw SoundCloudAccountError.authenticationFailed(Self.errorDescription(from: data))
            }
            throw SoundCloudAccountError.libraryRequestFailed(Self.errorDescription(from: data))
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private static func errorDescription(from data: Data) -> String {
        guard let payload = try? JSONDecoder().decode(SoundCloudErrorPayload.self, from: data) else {
            return "SoundCloud returned an unexpected response."
        }
        let detail = payload.errorDescription ?? payload.message ?? payload.error
        return String((detail ?? "SoundCloud returned an unexpected response.").prefix(240))
    }

    private func save(_ response: OAuthTokenResponse, preservingRefreshToken: String?) throws {
        guard !response.accessToken.isEmpty,
              let refreshToken = response.refreshToken ?? preservingRefreshToken,
              !refreshToken.isEmpty else {
            throw SoundCloudAccountError.tokenExchangeFailed("SoundCloud did not return usable access and refresh tokens.")
        }
        let value = StoredTokens(accessToken: response.accessToken, refreshToken: refreshToken,
                                 expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn ?? 3600)))
        if isAutoLoginEnabled && !keychainWrite(value, account: tokenAccount) {
            throw SoundCloudAccountError.keychainSaveFailed
        }
        tokens = value
        needsSignIn = false
    }

    private func clearLocalSession() {
        keychainDelete(account: tokenAccount)
        tokens = nil
        tracks = []
        nextTracksURL = nil
        username = nil
        avatarURL = nil
        isConnected = false
        needsSignIn = false
        UserDefaults.standard.removeObject(forKey: "SoundCloudUsername")
        UserDefaults.standard.removeObject(forKey: "SoundCloudAvatarURL")
    }

    private static func isAuthenticationFailure(_ error: Error) -> Bool {
        guard let error = error as? SoundCloudAccountError else { return false }
        return switch error {
        case .authenticationFailed, .tokenExchangeFailed, .missingSecret, .notConnected: true
        default: false
        }
    }

    private func keychainRead<Value: Decodable>(_ type: Value.Type, account: String) -> Value? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "org.soundhub.mac.soundcloud",
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func keychainWrite<Value: Encodable>(_ value: Value, account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "org.soundhub.mac.soundcloud",
                                    kSecAttrAccount as String: account]
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    private func keychainDelete(account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "org.soundhub.mac.soundcloud",
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }

    private static func tracksPageURL(path: String, limit: Int = 50) -> URL {
        var components = URLComponents(string: "https://api.soundcloud.com\(path)")!
        components.queryItems = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "linked_partitioning", value: "true")
        ]
        return components.url!
    }

    private static func audioMIMEType(for extensionValue: String) -> String? {
        switch extensionValue.lowercased() {
        case "mp3", "mp2": "audio/mpeg"
        case "wav": "audio/wav"
        case "aif", "aiff": "audio/aiff"
        case "flac": "audio/flac"
        case "ogg": "audio/ogg"
        case "aac": "audio/aac"
        case "m4a": "audio/mp4"
        case "amr": "audio/amr"
        case "wma": "audio/x-ms-wma"
        default: nil
        }
    }

    private static func uploadFields(title: String, artist: String?, description: String?,
                                     genre: String?, sharing: String) -> [String: String] {
        var fields = ["track[title]": title, "track[sharing]": sharing]
        if let artist, !artist.isEmpty { fields["track[artist]"] = artist }
        if let description, !description.isEmpty { fields["track[description]"] = description }
        if let genre, !genre.isEmpty { fields["track[genre]"] = genre }
        return fields
    }

    nonisolated private static func artworkMIMEType(for extensionName: String) -> String? {
        switch extensionName.lowercased() { case "jpg", "jpeg": "image/jpeg"; case "png": "image/png"; default: nil }
    }

    nonisolated private static func makeMultipartBody(sourceURL: URL, mimeType: String,
                                                      fields: [String: String], artworkURL: URL? = nil) throws -> (URL, String) {
        let boundary = "SoundHub-\(UUID().uuidString)"
        let bodyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("soundhub-upload-\(UUID().uuidString).multipart")
        guard FileManager.default.createFile(atPath: bodyURL.path, contents: nil),
              let output = try? FileHandle(forWritingTo: bodyURL),
              let input = try? FileHandle(forReadingFrom: sourceURL) else {
            throw SoundCloudAccountError.invalidUpload("Couldn't prepare the audio file for upload.")
        }
        var keepBody = false
        defer {
            try? output.close()
            try? input.close()
            if !keepBody { try? FileManager.default.removeItem(at: bodyURL) }
        }

        func write(_ value: String) throws {
            try output.write(contentsOf: Data(value.utf8))
        }
        for name in fields.keys.sorted() {
            guard let value = fields[name] else { continue }
            try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        let safeExtension = sourceURL.pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let filename = "soundhub-upload.\(safeExtension)"
        try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"track[asset_data]\"; filename=\"\(filename)\"\r\nContent-Type: \(mimeType)\r\n\r\n")
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            try output.write(contentsOf: chunk)
        }
        try write("\r\n")
        if let artworkURL, let artworkMIME = artworkMIMEType(for: artworkURL.pathExtension),
           let artwork = try? Data(contentsOf: artworkURL), artwork.count <= 2 * 1024 * 1024 {
            let safeExtension = artworkURL.pathExtension.lowercased() == "jpeg" ? "jpg" : artworkURL.pathExtension.lowercased()
            try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"track[artwork_data]\"; filename=\"soundhub-artwork.\(safeExtension)\"\r\nContent-Type: \(artworkMIME)\r\n\r\n")
            try output.write(contentsOf: artwork)
            try write("\r\n")
        }
        try write("--\(boundary)--\r\n")
        keepBody = true
        return (bodyURL, "multipart/form-data; boundary=\(boundary)")
    }

    private static func uploadFile(request: URLRequest, fileURL: URL,
                                   progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, URLResponse) {
        let taskBox = SoundCloudUploadTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                let delegate = SoundCloudUploadDelegate(progress: progress) { result in
                    continuation.resume(with: result)
                }
                let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
                delegate.session = session
                let task = session.uploadTask(with: request, fromFile: fileURL)
                delegate.task = task
                taskBox.install(task)
                task.resume()
            }
        } onCancel: {
            taskBox.cancel()
        }
    }

    private static func isUploadCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    private static func validateHTTP(_ response: HTTPURLResponse, body: Data) throws {
        guard (200..<300).contains(response.statusCode) else {
            let detail = Self.errorDescription(from: body)
            if response.statusCode == 401 {
                throw SoundCloudAccountError.authenticationFailed(detail)
            }
            throw SoundCloudAccountError.requestFailed("SoundCloud returned HTTP \(response.statusCode): \(detail)")
        }
    }

    private static func isAllowedPlaybackURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        let allowed = host == "playback.media-streaming.soundcloud.cloud" ||
            host.hasSuffix(".sndcdn.com") || host.hasSuffix(".soundcloud.cloud")
        guard allowed else { return false }
        if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.query,
           query.range(of: "(^|&)(oauth_token|access_token)=", options: [.regularExpression, .caseInsensitive]) != nil {
            return false
        }
        return true
    }

    /// SoundCloud now returns authenticated API URLs for HLS transcodings in
    /// some responses instead of direct CDN URLs. Resolve those URLs with HEAD
    /// so AVPlayer receives the signed CDN redirect and never needs the user's
    /// OAuth token.
    private func authenticatedStreamRedirect(from url: URL, token: String) async throws -> URL {
        guard Self.isAuthenticatedStreamEndpoint(url) else {
            throw SoundCloudAccountError.invalidAPIURL
        }
        var currentURL = url
        for _ in 0..<3 {
            // Only send the OAuth credential to a validated SoundCloud API URL.
            guard Self.isAuthenticatedStreamEndpoint(currentURL) else {
                throw SoundCloudAccountError.invalidAPIURL
            }
            var request = URLRequest(url: currentURL)
            request.httpMethod = "HEAD"
            request.timeoutInterval = 15
            request.setValue("OAuth \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            let delegate = SoundCloudNoRedirectDelegate()
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            let (_, responseValue) = try await session.data(for: request)
            session.invalidateAndCancel()
            guard let response = responseValue as? HTTPURLResponse else {
                throw SoundCloudAccountError.playbackUnavailable("SoundCloud returned an invalid stream redirect.")
            }
            if response.statusCode == 401 {
                throw SoundCloudAccountError.authenticationFailed("SoundCloud rejected the playback session.")
            }
            guard (300..<400).contains(response.statusCode),
                  let location = response.value(forHTTPHeaderField: "Location"),
                  let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
                throw SoundCloudAccountError.playbackUnavailable(
                    "SoundCloud could not resolve the stream URL (HTTP \(response.statusCode))."
                )
            }
            if Self.isAllowedPlaybackURL(nextURL) { return nextURL }
            guard Self.isAuthenticatedStreamEndpoint(nextURL) else {
                throw SoundCloudAccountError.playbackUnavailable("SoundCloud returned an unsupported stream redirect.")
            }
            currentURL = nextURL
        }
        throw SoundCloudAccountError.playbackUnavailable("SoundCloud returned too many stream redirects.")
    }

    private static func isAuthenticatedStreamEndpoint(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "api.soundcloud.com",
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        return url.path.range(of: "^/tracks/[^/]+/streams/[^/]+(?:/(?:hls|http))?/?$", options: .regularExpression) != nil
    }

    private static func allowedNextTracksURL(_ url: URL?, path: String = "/me/tracks") -> URL? {
        guard let url, url.scheme == "https", url.host == "api.soundcloud.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.path == path else {
            return nil
        }
        return url
    }

    private static func cachedTracks(forKey key: String) -> [SoundCloudLibraryTrack] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SoundCloudLibraryTrack].self, from: data)) ?? []
    }

    private static func cacheTracks(_ tracks: [SoundCloudLibraryTrack], key: String) {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func clearCache(_ key: String) {
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func randomToken(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private struct OAuthTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int?
    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
    }
}

private final class SoundCloudUploadTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var wasCancelled = false

    func install(_ task: URLSessionTask) {
        lock.lock()
        let cancelImmediately = wasCancelled
        if !cancelImmediately { self.task = task }
        lock.unlock()
        if cancelImmediately { task.cancel() }
    }

    func cancel() {
        lock.lock()
        wasCancelled = true
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
    }
}

private final class SoundCloudUploadDelegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private var completion: ((Result<(Data, URLResponse), Error>) -> Void)?
    private var response: URLResponse?
    private var responseData = Data()
    private var responseTooLarge = false
    var session: URLSession?
    weak var task: URLSessionTask?

    init(progress: @escaping @Sendable (Double) -> Void,
         completion: @escaping (Result<(Data, URLResponse), Error>) -> Void) {
        self.progress = progress
        self.completion = completion
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        progress(min(max(Double(totalBytesSent) / Double(totalBytesExpectedToSend), 0), 1))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        self.response = response
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !responseTooLarge else { return }
        if responseData.count + data.count > 1_048_576 {
            responseTooLarge = true
            dataTask.cancel()
            return
        }
        responseData.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<(Data, URLResponse), Error>
        if let error {
            result = .failure(error)
        } else if responseTooLarge {
            result = .failure(SoundCloudAccountError.uploadFailed("SoundCloud returned an unexpectedly large response."))
        } else if let response {
            result = .success((responseData, response))
        } else {
            result = .failure(SoundCloudAccountError.uploadFailed("SoundCloud did not return an upload response."))
        }
        let finish = completion
        completion = nil
        finish?(result)
        self.session?.finishTasksAndInvalidate()
        self.session = nil
    }
}

private struct SoundCloudErrorPayload: Decodable {
    let error: String?
    let errorDescription: String?
    let message: String?
    private enum CodingKeys: String, CodingKey {
        case error, message, errorDescription = "error_description"
    }
}

private struct StoredTokens: Codable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
}

private struct SoundCloudProfile: Decodable {
    let username: String
    let avatarURL: String?

    private enum CodingKeys: String, CodingKey {
        case username
        case avatarURL = "avatar_url"
    }
}

private struct SoundCloudTrackPage: Decodable {
    let collection: [SoundCloudLibraryTrack]
    let nextHref: URL?
    private enum CodingKeys: String, CodingKey { case collection, nextHref = "next_href" }
}

private struct SoundCloudStreamLinks: Decodable {
    let hlsAAC160URL: URL?
    let hlsAAC96URL: URL?
    let previewMP3128URL: URL?

    private enum CodingKeys: String, CodingKey {
        case hlsAAC160URL = "hls_aac_160_url"
        case hlsAAC96URL = "hls_aac_96_url"
        case previewMP3128URL = "preview_mp3_128_url"
    }
}

private final class SoundCloudNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class SoundCloudCallbackServer: @unchecked Sendable {
    private var descriptor: Int32 = -1

    func waitForCallback(opening authorizationURL: URL) async throws -> URLComponents {
        try bindLoopback()
        defer { closeSocket() }
        DispatchQueue.main.async { NSWorkspace.shared.open(authorizationURL) }
        return try await Task.detached(priority: .userInitiated) { [self] in
            try acceptCallback()
        }.value
    }

    private func bindLoopback() throws {
        descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw callbackError() }

        var reuseAddress: Int32 = 1
        _ = withUnsafePointer(to: &reuseAddress) {
            Darwin.setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, $0, socklen_t(MemoryLayout<Int32>.size))
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(49832).bigEndian
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            closeSocket()
            throw SoundCloudAccountError.callbackListenerFailed("The loopback address is invalid.")
        }

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let error = callbackError()
            closeSocket()
            throw error
        }
        guard Darwin.listen(descriptor, 1) == 0 else {
            let error = callbackError()
            closeSocket()
            throw error
        }
    }

    private func acceptCallback() throws -> URLComponents {
        var clientAddress = sockaddr_in()
        var clientLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let client = withUnsafeMutablePointer(to: &clientAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.accept(descriptor, $0, &clientLength)
            }
        }
        guard client >= 0 else { throw callbackError() }
        defer { Darwin.close(client) }

        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        while request.count < 16_384 && request.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.recv(client, $0.baseAddress!, $0.count, 0)
            }
            guard count > 0 else { throw SoundCloudAccountError.invalidCallback }
            request.append(contentsOf: buffer.prefix(count))
        }

        guard let components = Self.parseCallback(request) else {
            writeResponse("400 Bad Request", to: client)
            throw SoundCloudAccountError.invalidCallback
        }
        writeResponse("200 OK", to: client)
        return components
    }

    private func writeResponse(_ status: String, to client: Int32) {
        let body = "SoundHub received the SoundCloud response. You can return to the app."
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        let bytes = Array(response.utf8)
        bytes.withUnsafeBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            _ = Darwin.send(client, address, bytes.count, 0)
        }
    }

    private func closeSocket() {
        if descriptor >= 0 {
            Darwin.close(descriptor)
            descriptor = -1
        }
    }

    private func callbackError() -> SoundCloudAccountError {
        let message = String(cString: strerror(errno))
        return .callbackListenerFailed("127.0.0.1:49832: \(message) (\(errno))")
    }

    private static func parseCallback(_ data: Data) -> URLComponents? {
        let request = String(decoding: data, as: UTF8.self)
        guard let line = request.components(separatedBy: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
              let url = URL(string: "http://127.0.0.1:49832\(parts[1])"),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "127.0.0.1", components.port == 49832,
              components.path == "/callback" else { return nil }
        return components
    }
}

private enum SoundCloudAccountError: Error, LocalizedError {
    case invalidURL, invalidState, denied(String), missingCode, tokenExchangeFailed(String)
    case libraryRequestFailed(String), authenticationFailed(String), invalidAPIURL, notConnected, busy, missingSecret, keychainSaveFailed
    case callbackListenerFailed(String), invalidCallback, playbackUnavailable(String)
    case invalidUpload(String), uploadFailed(String), requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Couldn't prepare the SoundCloud sign-in link."
        case .invalidState: "SoundCloud authorization could not be verified. Please try again."
        case .denied(let detail): "SoundCloud authorization failed: \(detail)"
        case .missingCode: "SoundCloud did not return an authorization code."
        case .tokenExchangeFailed(let detail): "SoundCloud sign-in failed: \(detail)"
        case .libraryRequestFailed(let detail): "Couldn't load your SoundCloud account or uploads: \(detail)"
        case .authenticationFailed(let detail): "Your SoundCloud session needs sign-in again: \(detail)"
        case .invalidAPIURL: "SoundCloud returned an unexpected API address."
        case .notConnected: "Connect your SoundCloud account first."
        case .busy: "SoundCloud is already handling another request. Please wait and try again."
        case .missingSecret: "Re-enter the SoundCloud Client Secret and connect again."
        case .keychainSaveFailed: "macOS Keychain couldn't save your SoundCloud session."
        case .callbackListenerFailed(let detail): "Couldn't listen on the SoundCloud callback address: \(detail)"
        case .invalidCallback: "SoundCloud returned an invalid callback response."
        case .playbackUnavailable(let detail): "SoundCloud playback unavailable: \(detail)"
        case .invalidUpload(let detail): "Invalid SoundCloud upload: \(detail)"
        case .uploadFailed(let detail): "SoundCloud upload failed: \(detail)"
        case .requestFailed(let detail): "SoundCloud request failed: \(detail)"
        }
    }
}
