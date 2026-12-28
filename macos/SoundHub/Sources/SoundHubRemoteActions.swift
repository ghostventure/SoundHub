import Foundation
import UniformTypeIdentifiers

struct SoundHubProfileDetails: Codable, Hashable {
    var email: String
    var bio: String
    var location: String
    var website: String

    static let empty = SoundHubProfileDetails(email: "", bio: "", location: "", website: "")

    init(email: String = "", bio: String = "", location: String = "", website: String = "") {
        self.email = email
        self.bio = bio
        self.location = location
        self.website = website
    }
}

/// Public account fields returned by the authenticated SoundHub API.
struct SoundHubRemoteUser: Decodable, Identifiable, Hashable {
    let id: Int
    let username: String
    let email: String?
    let profilePic: String?
}

/// JSON envelope returned by login and signup.
struct SoundHubRemoteAuthResponse: Decodable {
    let user: SoundHubRemoteUser
}

/// Payload used to create a song or a branch. Author identity is derived by the server session.
struct SoundHubRemoteSongInput: Encodable {
    let title: String
    let genre: String?
    let description: String?
    let url: String?
    let rootId: String?
    let parentId: String?

    init(title: String, genre: String? = nil, description: String? = nil,
         url: String? = nil, rootId: String? = nil, parentId: String? = nil) {
        self.title = title
        self.genre = genre
        self.description = description
        self.url = url
        self.rootId = rootId
        self.parentId = parentId
    }
}

struct SoundHubRemoteVoteInput: Encodable {
    let songId: String
    let vote: Int
}

struct SoundHubRemoteFavoriteInput: Encodable {
    let songId: String
}

struct SoundHubRemoteProfileInput: Encodable {
    let username: String
    let profilePic: String?

    private enum CodingKeys: String, CodingKey { case username, profilePic }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(username, forKey: .username)
        if let profilePic {
            try values.encode(profilePic, forKey: .profilePic)
        } else {
            try values.encodeNil(forKey: .profilePic)
        }
    }
}

private struct SoundHubRemotePasswordInput: Encodable {
    let currentPassword: String
    let newPassword: String
}

struct SoundHubSoundCloudTrack: Decodable {
    let title: String
    let artist: String
    let genre: String
    let description: String
    let permalink: String
    let artworkURL: String?
    let playableURL: String?
}

private struct SoundHubSoundCloudResolveResponse: Decodable {
    let track: SoundHubSoundCloudTrack
}

private struct SoundHubSoundCloudPlaybackResponse: Decodable {
    let playableURL: String
}

private struct SoundHubUploadSigningInput: Encodable {
    let kind: String
    let contentType: String
    let contentLength: Int64
}

private struct SoundHubUploadSigningResponse: Decodable {
    let uploadUrl: String
    let fields: [String: String]
    let publicURL: String
}

private struct SoundHubServiceReadiness: Decodable {
    let status: String
}

private struct SoundHubProfileDetailsResponse: Decodable {
    let profile: SoundHubProfileDetails
}

enum SoundHubUploadKind: String {
    case audio
    case profileImage
}

private struct SoundHubRemoteSongResponse: Decodable {
    let song: SoundHubSong
}

private struct SoundHubSoundCloudResolveInput: Encodable {
    let url: String
}

/// Session-cookie client for the authenticated, versioned SoundHub API.
/// It deliberately sends no client-supplied user ID or author identity on member writes.
struct SoundHubRemoteActions {
    let baseURL: URL
    private let session: URLSession
    private let timeoutInterval: TimeInterval
    private let redirectDelegate: SoundHubSameOriginRedirectDelegate?

    init(baseURL: URL, session: URLSession? = nil, timeoutInterval: TimeInterval = 20) {
        self.baseURL = baseURL
        self.timeoutInterval = timeoutInterval

        if let session {
            self.session = session
            self.redirectDelegate = nil
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.httpCookieStorage = HTTPCookieStorage.shared
            configuration.httpShouldSetCookies = true
            configuration.httpCookieAcceptPolicy = .always
            configuration.timeoutIntervalForRequest = timeoutInterval
            configuration.timeoutIntervalForResource = timeoutInterval + 10
            let delegate = SoundHubSameOriginRedirectDelegate()
            self.redirectDelegate = delegate
            self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        }
    }

    func checkReadiness() async throws {
        let response: SoundHubServiceReadiness = try await send(path: "readyz", method: "GET")
        guard response.status == "ready" else { throw SoundHubAPIError.invalidResponse }
    }

    func profileDetails() async throws -> SoundHubProfileDetails {
        let response: SoundHubProfileDetailsResponse = try await send(path: "api/v2/me/profile/metadata", method: "GET")
        return response.profile
    }

    func updateProfileDetails(_ details: SoundHubProfileDetails) async throws -> SoundHubProfileDetails {
        let response: SoundHubProfileDetailsResponse = try await send(
            path: "api/v2/me/profile/metadata", method: "PUT", body: details
        )
        return response.profile
    }

    func signup(username: String, password: String, email: String?) async throws -> SoundHubRemoteUser {
        let response: SoundHubRemoteAuthResponse = try await send(
            path: "api/v2/auth/signup", method: "POST",
            body: SignupInput(username: username, password: password, email: email)
        )
        return response.user
    }

    func login(username: String, password: String) async throws -> SoundHubRemoteUser {
        let response: SoundHubRemoteAuthResponse = try await send(
            path: "api/v2/auth/login", method: "POST",
            body: LoginInput(username: username, password: password)
        )
        return response.user
    }

    func logout() async throws {
        try await sendWithoutResponse(path: "api/v2/auth/logout", method: "POST")
    }

    func currentUser() async throws -> SoundHubRemoteUser {
        let response: SoundHubRemoteAuthResponse = try await send(path: "api/v2/me", method: "GET")
        return response.user
    }

    func songs(sort: SoundHubCatalogSort, page: Int, query: String? = nil) async throws -> SoundHubSongPage {
        guard page > 0 else { throw SoundHubAPIError.invalidPage }
        var queryItems = [URLQueryItem(name: "sort", value: sort.rawValue),
                          URLQueryItem(name: "page", value: String(page))]
        let search = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !search.isEmpty { queryItems.append(URLQueryItem(name: "q", value: search)) }
        return try await send(
            path: "api/v2/songs",
            method: "GET",
            query: queryItems
        )
    }

    func tree(rootID: String) async throws -> [SoundHubSong] {
        try await send(path: "api/v2/songs/\(Self.pathComponent(rootID))/tree", method: "GET")
    }

    func mySongs() async throws -> [SoundHubSong] {
        try await send(path: "api/v2/me/songs", method: "GET")
    }

    func myBranches() async throws -> [SoundHubSong] {
        try await send(path: "api/v2/me/branches", method: "GET")
    }

    func myFavorites() async throws -> [SoundHubSong] {
        try await send(path: "api/v2/me/favorites", method: "GET")
    }

    func myVotes() async throws -> [SoundHubSong] {
        try await send(path: "api/v2/me/votes", method: "GET")
    }

    func createSong(_ input: SoundHubRemoteSongInput) async throws -> SoundHubSong {
        let response: SoundHubRemoteSongResponse = try await send(path: "api/v2/songs", method: "POST", body: input)
        return response.song
    }

    func addFavorite(songID: String) async throws {
        try await sendWithoutResponse(
            path: "api/v2/me/favorites", method: "POST",
            body: SoundHubRemoteFavoriteInput(songId: songID)
        )
    }

    func removeFavorite(songID: String) async throws {
        try await sendWithoutResponse(
            path: "api/v2/me/favorites/\(Self.pathComponent(songID))", method: "DELETE"
        )
    }

    func recordBranch(from songID: String) async throws {
        try await sendWithoutResponse(
            path: "api/v2/me/branches", method: "POST",
            body: SoundHubRemoteFavoriteInput(songId: songID)
        )
    }

    func vote(songID: String, value: Int) async throws {
        guard value == -1 || value == 0 || value == 1 else { throw RemoteActionsError.invalidVote }
        try await sendWithoutResponse(
            path: "api/v2/me/votes", method: "POST",
            body: SoundHubRemoteVoteInput(songId: songID, vote: value)
        )
    }

    func updateProfile(username: String, profilePic: String?) async throws -> SoundHubRemoteUser {
        let response: SoundHubRemoteAuthResponse = try await send(
            path: "api/v2/me/profile", method: "PUT",
            body: SoundHubRemoteProfileInput(username: username, profilePic: profilePic)
        )
        return response.user
    }

    func changePassword(currentPassword: String, newPassword: String) async throws {
        try await sendWithoutResponse(
            path: "api/v2/me/password", method: "PUT",
            body: SoundHubRemotePasswordInput(currentPassword: currentPassword, newPassword: newPassword)
        )
    }

    func resolveSoundCloudTrack(url: String) async throws -> SoundHubSoundCloudTrack {
        let response: SoundHubSoundCloudResolveResponse = try await send(
            path: "api/v2/soundcloud/resolve", method: "POST",
            body: SoundHubSoundCloudResolveInput(url: url)
        )
        return response.track
    }

    /// Resolves an authenticated, short-lived SoundCloud CDN URL for AVPlayer.
    /// The SoundCloud OAuth token remains on the SoundHub server.
    func resolveSoundCloudPlaybackURL(trackURL: String) async throws -> URL {
        let response: SoundHubSoundCloudPlaybackResponse = try await send(
            path: "api/v2/soundcloud/playback", method: "POST",
            body: SoundHubSoundCloudResolveInput(url: trackURL)
        )
        guard let playableURL = URL(string: response.playableURL),
              Self.isAllowedSoundCloudMediaURL(playableURL) else {
            throw RemoteActionsError.invalidSoundCloudPlaybackURL
        }
        return playableURL
    }

    /// Requests a short-lived session-authorized S3 POST policy, uploads the
    /// selected file, and returns its public media URL. No bucket credentials
    /// are sent to or stored by the Mac app.
    func uploadMedia(fileURL: URL, kind: SoundHubUploadKind) async throws -> String {
        let hasSecurityScope = fileURL.startAccessingSecurityScopedResource()
        defer { if hasSecurityScope { fileURL.stopAccessingSecurityScopedResource() } }

        let size = try Self.validateUploadFile(at: fileURL, kind: kind)
        guard let contentType = Self.uploadContentType(for: fileURL, kind: kind) else {
            throw RemoteActionsError.invalidUploadFile
        }
        let signing: SoundHubUploadSigningResponse = try await send(
            path: "api/v2/uploads/sign", method: "POST",
            body: SoundHubUploadSigningInput(kind: kind.rawValue,
                                             contentType: contentType,
                                             contentLength: size)
        )
        guard let uploadURL = URL(string: signing.uploadUrl),
              Self.isSecureExternalURL(uploadURL),
              let publicURL = URL(string: signing.publicURL),
              Self.isSecureExternalURL(publicURL) else {
            throw RemoteActionsError.invalidUploadURL
        }

        let boundary = "SoundHub-\(UUID().uuidString)"
        let bodyURL = try Self.makeMultipartUploadFile(
            sourceURL: fileURL,
            expectedSize: size,
            fields: signing.fields,
            contentType: contentType,
            boundary: boundary
        )
        defer { try? FileManager.default.removeItem(at: bodyURL) }

        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = max(timeoutInterval, 120)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = max(timeoutInterval, 120)
        configuration.timeoutIntervalForResource = max(timeoutInterval + 120, 300)
        let uploadSession = URLSession(configuration: configuration)
        defer { uploadSession.invalidateAndCancel() }
        let (_, response) = try await uploadSession.upload(for: request, fromFile: bodyURL)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw RemoteActionsError.uploadFailed
        }
        return publicURL.absoluteString
    }

    static func validateUploadFile(at fileURL: URL, kind: SoundHubUploadKind) throws -> Int64 {
        let hasSecurityScope = fileURL.startAccessingSecurityScopedResource()
        defer { if hasSecurityScope { fileURL.stopAccessingSecurityScopedResource() } }
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let maxBytes: Int64 = kind == .audio ? 50 * 1024 * 1024 : 5 * 1024 * 1024
        guard let size = attributes[.size] as? NSNumber, size.int64Value > 0,
              size.int64Value <= maxBytes,
              uploadContentType(for: fileURL, kind: kind) != nil else {
            throw RemoteActionsError.invalidUploadFile
        }
        return size.int64Value
    }

    private static func uploadContentType(for fileURL: URL, kind: SoundHubUploadKind) -> String? {
        let ext = fileURL.pathExtension.lowercased()
        guard let type = UTType(filenameExtension: ext), let mime = type.preferredMIMEType else { return nil }
        let allowedAudio = ["audio/mpeg", "audio/mp4", "audio/aac", "audio/wav", "audio/x-wav", "audio/ogg", "audio/flac"]
        let allowedImages = ["image/jpeg", "image/png", "image/webp"]
        switch kind {
        case .audio: return allowedAudio.contains(mime) ? mime : nil
        case .profileImage: return allowedImages.contains(mime) ? mime : nil
        }
    }

    private func send<Response: Decodable>(
        path: String,
        method: String,
        query: [URLQueryItem] = []
    ) async throws -> Response {
        let data = try await perform(path: path, method: method, query: query, body: Optional<EmptyBody>.none)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw SoundHubAPIError.decoding(error.localizedDescription)
        }
    }

    private func send<Response: Decodable, Body: Encodable>(
        path: String,
        method: String,
        body: Body
    ) async throws -> Response {
        let data = try await perform(path: path, method: method, query: [], body: body)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw SoundHubAPIError.decoding(error.localizedDescription)
        }
    }

    private func sendWithoutResponse(path: String, method: String) async throws {
        _ = try await perform(path: path, method: method, query: [], body: Optional<EmptyBody>.none)
    }

    private func sendWithoutResponse<Body: Encodable>(path: String, method: String, body: Body) async throws {
        _ = try await perform(path: path, method: method, query: [], body: body)
    }

    private func perform<Body: Encodable>(
        path: String,
        method: String,
        query: [URLQueryItem],
        body: Body?
    ) async throws -> Data {
        guard Self.isAllowedServiceURL(baseURL) else { throw SoundHubAPIError.invalidBaseURL }
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw SoundHubAPIError.invalidBaseURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw SoundHubAPIError.encoding(error.localizedDescription)
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SoundHubAPIError.transport(error.localizedDescription)
        }
        guard let httpResponse = response as? HTTPURLResponse else { throw SoundHubAPIError.invalidResponse }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw SoundHubAPIError.httpStatus(httpResponse.statusCode)
        }
        return data
    }

    static func isAllowedServiceURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(),
              url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return false }
        if scheme == "https" { return true }
        guard scheme == "http" else { return false }
        return ["localhost", "127.0.0.1", "::1"].contains(host)
    }

    private static func isSecureExternalURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil
            && url.fragment == nil && (url.port == nil || url.port == 443)
    }

    private static func makeMultipartUploadFile(
        sourceURL: URL,
        expectedSize: Int64,
        fields: [String: String],
        contentType: String,
        boundary: String
    ) throws -> URL {
        guard fields.count <= 32,
              fields.allSatisfy({
                  $0.key.range(of: "^[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil
                      && $0.value.utf8.count <= 16_384
                      && !$0.value.contains("\r") && !$0.value.contains("\n")
              }) else {
            throw RemoteActionsError.invalidUploadURL
        }

        let fileManager = FileManager.default
        let bodyURL = fileManager.temporaryDirectory
            .appendingPathComponent("soundhub-upload-\(UUID().uuidString).multipart")
        guard fileManager.createFile(atPath: bodyURL.path, contents: nil,
                                     attributes: [.posixPermissions: 0o600]) else {
            throw RemoteActionsError.uploadFailed
        }
        var keepBodyFile = false
        defer {
            if !keepBodyFile { try? fileManager.removeItem(at: bodyURL) }
        }

        let source = try FileHandle(forReadingFrom: sourceURL)
        defer { try? source.close() }
        let output = try FileHandle(forWritingTo: bodyURL)
        defer { try? output.close() }

        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            try output.write(contentsOf: Data("--\(boundary)\r\n".utf8))
            try output.write(contentsOf: Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            try output.write(contentsOf: Data("\(value)\r\n".utf8))
        }

        let filename = sourceURL.lastPathComponent
            .replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
        try output.write(contentsOf: Data("--\(boundary)\r\n".utf8))
        try output.write(contentsOf: Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        try output.write(contentsOf: Data("Content-Type: \(contentType)\r\n\r\n".utf8))

        var copiedBytes: Int64 = 0
        while let chunk = try source.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            copiedBytes += Int64(chunk.count)
            guard copiedBytes <= expectedSize else { throw RemoteActionsError.invalidUploadFile }
            try output.write(contentsOf: chunk)
        }
        guard copiedBytes == expectedSize else { throw RemoteActionsError.invalidUploadFile }
        try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        try output.close()
        keepBodyFile = true
        return bodyURL
    }

    private static func isAllowedSoundCloudMediaURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        return host == "playback.media-streaming.soundcloud.cloud" ||
            host.hasSuffix(".sndcdn.com") || host.hasSuffix(".soundcloud.cloud")
    }

    private static func pathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? value
    }
}

/// Authenticated API requests may follow redirects only within their original
/// origin. This prevents a misconfigured or compromised backend from forwarding
/// a login request, session cookie, or write payload to another host.
private final class SoundHubSameOriginRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let source = response.url, let destination = request.url,
              Self.origin(of: source) == Self.origin(of: destination) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    private static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }
}

private enum RemoteActionsError: Error, LocalizedError {
    case invalidVote
    case invalidSoundCloudPlaybackURL
    case invalidUploadFile
    case invalidUploadURL
    case uploadFailed

    var errorDescription: String? {
        switch self {
        case .invalidVote: "Votes must be -1, 0, or 1."
        case .invalidSoundCloudPlaybackURL: "SoundCloud returned an invalid playback URL."
        case .invalidUploadFile: "This file type or size is not supported for upload."
        case .invalidUploadURL: "SoundHub returned an invalid media upload URL."
        case .uploadFailed: "The media upload failed. Check the file and try again."
        }
    }
}

private struct SignupInput: Encodable {
    let username: String
    let password: String
    let email: String?
}

private struct LoginInput: Encodable {
    let username: String
    let password: String
}

private struct EmptyBody: Encodable {}
