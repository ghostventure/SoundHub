import Combine
import Foundation

struct SoundCloudLocalPlaylist: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    let createdAt: Date
    var tracks: [SoundCloudLibraryTrack]

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), tracks: [SoundCloudLibraryTrack] = []) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.tracks = Self.uniqueTracks(tracks)
    }

    private static func uniqueTracks(_ tracks: [SoundCloudLibraryTrack]) -> [SoundCloudLibraryTrack] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.id).inserted }
    }
}

/// Personal, Mac-local playlists for SoundCloud tracks. The store persists
/// metadata only; audio remains on SoundCloud and is played from its stream.
@MainActor
final class SoundCloudPlaylistStore: ObservableObject {
    @Published private(set) var playlists: [SoundCloudLocalPlaylist] = []
    @Published private(set) var persistenceError: String?

    private let fileURL: URL
    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let supportDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = supportDirectory.appendingPathComponent("SoundHub", isDirectory: true)
        fileURL = directory.appendingPathComponent("soundcloud-playlists.json")
        load()
    }

    @discardableResult
    func createPlaylist(name: String) -> UUID? {
        let cleanName = cleanedName(name)
        guard !cleanName.isEmpty else { return nil }
        let playlist = SoundCloudLocalPlaylist(name: cleanName)
        playlists.insert(playlist, at: 0)
        persist()
        return playlist.id
    }

    func renamePlaylist(_ playlistID: UUID, to name: String) -> Bool {
        let cleanName = cleanedName(name)
        guard !cleanName.isEmpty, let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return false
        }
        playlists[index].name = cleanName
        persist()
        return true
    }

    @discardableResult
    func duplicatePlaylist(_ playlistID: UUID) -> UUID? {
        guard let sourceIndex = playlists.firstIndex(where: { $0.id == playlistID }) else { return nil }
        let source = playlists[sourceIndex]
        let copyName = String("\(source.name) Copy".prefix(60))
        let duplicate = SoundCloudLocalPlaylist(name: copyName, tracks: source.tracks)
        playlists.insert(duplicate, at: sourceIndex + 1)
        persist()
        return duplicate.id
    }

    func deletePlaylist(_ playlistID: UUID) {
        let originalCount = playlists.count
        playlists.removeAll { $0.id == playlistID }
        if playlists.count != originalCount { persist() }
    }

    /// Returns false when the playlist does not exist or already has this track.
    @discardableResult
    func addTrack(_ track: SoundCloudLibraryTrack, to playlistID: UUID) -> Bool {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }),
              !playlists[index].tracks.contains(where: { $0.id == track.id }) else { return false }
        playlists[index].tracks.append(track)
        persist()
        return true
    }

    func removeTrack(_ trackID: String, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let originalCount = playlists[index].tracks.count
        playlists[index].tracks.removeAll { $0.id == trackID }
        if playlists[index].tracks.count != originalCount { persist() }
    }

    @discardableResult
    func restoreTrack(_ track: SoundCloudLibraryTrack, to playlistID: UUID, at index: Int) -> Bool {
        guard let playlistIndex = playlists.firstIndex(where: { $0.id == playlistID }),
              !playlists[playlistIndex].tracks.contains(where: { $0.id == track.id }) else { return false }
        let insertionIndex = min(max(0, index), playlists[playlistIndex].tracks.count)
        playlists[playlistIndex].tracks.insert(track, at: insertionIndex)
        persist()
        return true
    }

    /// Reorders one item. Destination follows drag-and-drop insertion semantics
    /// and is clamped so stale view indices cannot crash the store.
    func moveTrack(in playlistID: UUID, from sourceIndex: Int, to destinationIndex: Int) {
        guard let playlistIndex = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var tracks = playlists[playlistIndex].tracks
        guard tracks.indices.contains(sourceIndex), !tracks.isEmpty else { return }
        let track = tracks.remove(at: sourceIndex)
        let insertionIndex = min(max(0, destinationIndex), tracks.count)
        tracks.insert(track, at: insertionIndex)
        guard tracks != playlists[playlistIndex].tracks else { return }
        playlists[playlistIndex].tracks = tracks
        persist()
    }

    /// Applies a complete order only when it contains exactly the current track IDs.
    func reorderTracks(in playlistID: UUID, orderedIDs: [String]) -> Bool {
        guard let playlistIndex = playlists.firstIndex(where: { $0.id == playlistID }) else { return false }
        let currentTracks = playlists[playlistIndex].tracks
        guard orderedIDs.count == currentTracks.count,
              Set(orderedIDs).count == orderedIDs.count,
              Set(orderedIDs) == Set(currentTracks.map(\.id)) else { return false }
        let tracksByID = Dictionary(uniqueKeysWithValues: currentTracks.map { ($0.id, $0) })
        playlists[playlistIndex].tracks = orderedIDs.compactMap { tracksByID[$0] }
        persist()
        return true
    }

    private func load() {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode([SoundCloudLocalPlaylist].self, from: data)
            playlists = decoded.map { playlist in
                SoundCloudLocalPlaylist(id: playlist.id, name: cleanedName(playlist.name),
                                        createdAt: playlist.createdAt, tracks: playlist.tracks)
            }.filter { !$0.name.isEmpty }
        } catch {
            persistenceError = "Couldn't load local SoundCloud playlists: \(error.localizedDescription)"
        }
    }

    private func persist() {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(playlists)
            try data.write(to: fileURL, options: .atomic)
            persistenceError = nil
        } catch {
            persistenceError = "Couldn't save local SoundCloud playlists: \(error.localizedDescription)"
        }
    }

    private func cleanedName(_ value: String) -> String {
        String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }
}
