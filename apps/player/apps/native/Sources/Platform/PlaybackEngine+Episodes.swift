import OSLog

private let episodeLog = Logger(subsystem: "com.kinosail.player", category: "episodes")
@MainActor private var automaticEpisodes = 0

extension PlaybackEngine {
    static let automaticEpisodeLimit = 3

    static func viewerActed() { automaticEpisodes = 0 }

    func finishIntoNextEpisode() async {
        guard !completed, let item = currentItem else { return }
        let attempt = generation
        completed = true
        wantsPlayback = false; nativeIntent.playing.withLock { $0 = false }
        player?.pause(); isPlaying = false; buffering = false
        saveProgress(watched: true)
        episodeLog.info("operation=auto-next outcome=credits-skipped")
        onCompleted?(item, source?.nextItemID)
        guard generation == attempt, completed else { return }
        await advanceEpisode(after: item)
    }

    func advanceEpisode(after item: MediaItem) async {
        guard item.kind == .video, let nextID = source?.nextItemID, let client, let store else { return }
        guard automaticEpisodes < Self.automaticEpisodeLimit else {
            episodeLog.info("operation=auto-next outcome=paused-for-viewer limit=\(Self.automaticEpisodeLimit)")
            return
        }
        let attempt = generation
        automaticEpisodes += 1
        do {
            let next = try await client.item(id: nextID)
            try check(attempt)
            guard completed else { throw CancellationError() }
            try await play(next, client: client, store: store, after: attempt)
            episodeLog.info("operation=auto-next outcome=started session=\(attempt.uuidString, privacy: .public) count=\(automaticEpisodes)")
        } catch is CancellationError {
            episodeLog.debug("operation=auto-next outcome=cancelled session=\(attempt.uuidString, privacy: .public)")
        } catch {
            episodeLog.warning("operation=auto-next outcome=failed session=\(attempt.uuidString, privacy: .public) class=\(String(describing: type(of: error)), privacy: .public)")
        }
    }
}
