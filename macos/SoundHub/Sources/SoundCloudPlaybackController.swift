import AVFoundation
import AppKit
import Combine
import Foundation
import MediaPlayer

struct SoundCloudPlayableTrack: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let sourceURL: URL?
    let playableURL: URL

    init?(id: String, title: String, artist: String, artworkURL: URL? = nil,
          sourceURL: URL? = nil, playableURL: URL) {
        guard playableURL.scheme?.lowercased() == "https",
              !id.isEmpty, !title.isEmpty else { return nil }
        if let sourceURL {
            guard sourceURL.scheme?.lowercased() == "https",
                  ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com"].contains(sourceURL.host?.lowercased() ?? "") else { return nil }
        }
        self.id = id
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.sourceURL = sourceURL
        self.playableURL = playableURL
    }
}

@MainActor
final class SoundCloudPlaybackController: ObservableObject {
    enum RepeatMode: String, CaseIterable, Identifiable {
        case off
        case one
        case all

        var id: String { rawValue }
    }

    @Published private(set) var queue: [SoundCloudPlayableTrack] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var statusMessage = "Choose a SoundCloud track to play."
    @Published var isShuffleEnabled = false {
        didSet { rebuildPlayOrder(keepingCurrentTrack: true) }
    }
    @Published var repeatMode: RepeatMode = .off

    private var player: AVPlayer?
    private var currentItemObservation: NSKeyValueObservation?
    private var periodicTimeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var playOrder: [Int] = []
    private var playOrderCursor = 0
    private var playedIndices: [Int] = []
    private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []

    init() {
        configureRemoteCommands()
    }

    var currentTrack: SoundCloudPlayableTrack? {
        guard let currentIndex, queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    var canSeek: Bool { duration.isFinite && duration > 0 }

    func playQueue(_ tracks: [SoundCloudPlayableTrack], startingAt index: Int = 0) {
        guard !tracks.isEmpty else {
            stop(clearQueue: true)
            statusMessage = "There are no playable tracks in this queue."
            return
        }
        queue = tracks
        let safeIndex = min(max(index, 0), tracks.count - 1)
        playedIndices = []
        rebuildPlayOrder(keepingCurrentTrack: false)
        currentIndex = safeIndex
        if let position = playOrder.firstIndex(of: safeIndex) { playOrderCursor = position }
        else {
            playOrder.insert(safeIndex, at: 0)
            playOrderCursor = 0
        }
        startCurrentTrack()
    }

    func append(_ tracks: [SoundCloudPlayableTrack]) {
        let existingIDs = Set(queue.map(\.id))
        let additions = tracks.filter { !existingIDs.contains($0.id) }
        guard !additions.isEmpty else { return }
        let oldCount = queue.count
        queue.append(contentsOf: additions)
        if isShuffleEnabled {
            let newIndices = Array(oldCount..<queue.count).shuffled()
            playOrder.append(contentsOf: newIndices)
        } else {
            playOrder.append(contentsOf: oldCount..<queue.count)
        }
        if currentIndex == nil {
            playOrderCursor = 0
            currentIndex = 0
            startCurrentTrack()
        }
        statusMessage = "Added \(additions.count) track\(additions.count == 1 ? "" : "s") to the queue."
    }

    func play(_ track: SoundCloudPlayableTrack) {
        if let index = queue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = index
            if let cursor = playOrder.firstIndex(of: index) { playOrderCursor = cursor }
            else {
                playOrder.insert(index, at: min(playOrderCursor + 1, playOrder.count))
                playOrderCursor = min(playOrderCursor + 1, playOrder.count - 1)
            }
        } else {
            queue = [track]
            currentIndex = 0
            playOrder = [0]
            playOrderCursor = 0
        }
        playedIndices = []
        startCurrentTrack()
    }

    func togglePlayPause() {
        guard player != nil else {
            if currentIndex == nil, let first = queue.first { play(first) }
            else { statusMessage = "Choose a SoundCloud track to play." }
            return
        }
        if isPlaying {
            player?.pause()
            isPlaying = false
            statusMessage = "Paused."
        } else {
            player?.play()
            isPlaying = true
            statusMessage = "Playing."
        }
        updateNowPlayingPlaybackState()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingPlaybackState()
    }

    func resume() {
        guard player != nil else { return }
        player?.play()
        isPlaying = true
        statusMessage = "Playing."
        updateNowPlayingPlaybackState()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if repeatMode == .one {
            seek(to: 0)
            resume()
            return
        }
        guard playOrderCursor + 1 < playOrder.count else {
            guard repeatMode == .all else {
                pause()
                seek(to: 0)
                statusMessage = "Queue finished."
                return
            }
            rebuildPlayOrder(keepingCurrentTrack: false)
            playOrderCursor = 0
            guard let index = playOrder.first else { return }
            play(index: index)
            return
        }
        playOrderCursor += 1
        play(index: playOrder[playOrderCursor])
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        if playedIndices.count > 1 {
            playedIndices.removeLast()
            guard let previousIndex = playedIndices.last else { return }
            if let cursor = playOrder.firstIndex(of: previousIndex) { playOrderCursor = cursor }
            play(index: previousIndex, recordsHistory: false)
        } else if playOrderCursor > 0 {
            playOrderCursor -= 1
            play(index: playOrder[playOrderCursor], recordsHistory: false)
        } else {
            seek(to: 0)
        }
    }

    func seek(to time: TimeInterval) {
        guard canSeek else { return }
        let clamped = min(max(time, 0), duration)
        player?.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        updateNowPlayingPlaybackState()
    }

    func seek(by offset: TimeInterval) {
        seek(to: currentTime + offset)
    }

    func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if index == currentIndex {
            if queue.count == 1 {
                stop(clearQueue: true)
                return
            }
            queue.remove(at: index)
            rebuildPlayOrder(keepingCurrentTrack: false)
            let nextIndex = min(index, queue.count - 1)
            currentIndex = nextIndex
            playOrderCursor = playOrder.firstIndex(of: nextIndex) ?? 0
            startCurrentTrack()
            return
        }
        queue.remove(at: index)
        if let currentIndex, index < currentIndex { self.currentIndex = currentIndex - 1 }
        rebuildPlayOrder(keepingCurrentTrack: true)
    }

    /// Moves an upcoming track in the visible queue without interrupting playback.
    /// Manual ordering is disabled while shuffle is on because shuffle uses a separate play order.
    func moveUpcomingTrack(from source: Int, to destination: Int) {
        guard !isShuffleEnabled,
              let currentIndex,
              queue.indices.contains(source),
              queue.indices.contains(destination),
              source > currentIndex,
              destination > currentIndex,
              source != destination else { return }
        let track = queue.remove(at: source)
        queue.insert(track, at: destination)
        rebuildPlayOrder(keepingCurrentTrack: true)
    }

    func clearUpcoming() {
        guard let currentTrack else {
            stop(clearQueue: true)
            return
        }
        queue = [currentTrack]
        self.currentIndex = 0
        playOrder = [0]
        playOrderCursor = 0
        playedIndices = [0]
    }

    func stop(clearQueue: Bool = false) {
        player?.pause()
        if let periodicTimeObserver, let player { player.removeTimeObserver(periodicTimeObserver) }
        periodicTimeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        currentItemObservation = nil
        player?.replaceCurrentItem(with: nil)
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        clearNowPlayingInfo()
        if clearQueue {
            queue = []
            currentIndex = nil
            playOrder = []
            playedIndices = []
        }
        statusMessage = "Playback stopped."
    }

    private func play(index: Int, recordsHistory: Bool = true) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        if recordsHistory {
            playedIndices.append(index)
            if playedIndices.count > 100 { playedIndices.removeFirst(playedIndices.count - 100) }
        }
        startCurrentTrack()
    }

    private func startCurrentTrack() {
        guard let track = currentTrack else { return }
        if let periodicTimeObserver, let player { player.removeTimeObserver(periodicTimeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        periodicTimeObserver = nil
        endObserver = nil
        currentItemObservation = nil
        currentTime = 0
        duration = 0
        statusMessage = "Loading \(track.title)…"

        let item = AVPlayerItem(url: track.playableURL)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        currentItemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, self.player?.currentItem === observedItem else { return }
                if observedItem.status == .failed {
                    self.isPlaying = false
                    self.statusMessage = observedItem.error?.localizedDescription ?? "This track could not be played."
                }
            }
        }
        periodicTimeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.currentTime = max(0, seconds) }
                let itemDuration = self.player?.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite && itemDuration > 0 { self.duration = itemDuration }
                self.updateNowPlayingPlaybackState()
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.next() }
        }
        newPlayer.play()
        isPlaying = true
        statusMessage = "Playing \(track.title)."
        updateNowPlayingInfo(for: track)
    }

    private func rebuildPlayOrder(keepingCurrentTrack: Bool) {
        guard !queue.isEmpty else {
            playOrder = []
            playOrderCursor = 0
            return
        }
        let current = keepingCurrentTrack ? currentIndex : nil
        if isShuffleEnabled {
            let rest = Array(queue.indices).filter { $0 != current }.shuffled()
            if let current {
                playOrder = [current] + rest
                playOrderCursor = 0
            } else {
                playOrder = rest
                playOrderCursor = 0
            }
        } else {
            playOrder = Array(queue.indices)
            if let current, let cursor = playOrder.firstIndex(of: current) { playOrderCursor = cursor }
            else { playOrderCursor = 0 }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { $0.resume(); return .success }
        register(center.pauseCommand) { $0.pause(); return .success }
        register(center.togglePlayPauseCommand) { $0.togglePlayPause(); return .success }
        register(center.nextTrackCommand) { $0.next(); return .success }
        register(center.previousTrackCommand) { $0.previous(); return .success }
        register(center.changePlaybackPositionCommand) { controller, event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            controller.seek(to: event.positionTime)
            return .success
        }
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
    }

    private func register(_ command: MPRemoteCommand,
                          handler: @escaping (SoundCloudPlaybackController) -> MPRemoteCommandHandlerStatus) {
        let target = command.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            return handler(self)
        }
        remoteCommandTargets.append((command, target))
    }

    private func register(_ command: MPRemoteCommand,
                          handler: @escaping (SoundCloudPlaybackController, MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        let target = command.addTarget { [weak self] event in
            guard let self else { return .commandFailed }
            return handler(self, event)
        }
        remoteCommandTargets.append((command, target))
    }

    private func updateNowPlayingInfo(for track: SoundCloudPlayableTrack) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        guard let artworkURL = track.artworkURL, artworkURL.scheme == "https" else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: artworkURL),
                  let image = NSImage(data: data), let self,
                  self.currentTrack?.id == track.id else { return }
            var latest = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
            latest[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = latest
        }
    }

    private func updateNowPlayingPlaybackState() {
        guard currentTrack != nil else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func clearNowPlayingInfo() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }
}
