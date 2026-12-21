import AVFoundation
import AVKit
import Observation
import OSLog
import Synchronization

private let playbackStartLog = Logger(subsystem: "com.kinosail.player", category: "playback-start")

struct PlayerTrack: Identifiable {
    let id: String
    let title: String

    static func audioTitle(_ name: String, hasLanguage: Bool, index: Int, count: Int) -> String {
        if hasLanguage, !name.isEmpty { return name }
        return count > 1 ? "Audio track \(index + 1)" : "Original audio"
    }

    static func embeddedSubtitleTitle(_ title: String) -> String {
        for role in ["Transcribed", "Forced"] where title.hasSuffix(" \(role)") {
            return String(title.dropLast(role.count + 1)) + " · " + role
        }
        return title
    }
}

final class NativePlaybackIntent: Sendable {
    let playing = Mutex<Bool?>(nil)
}

@MainActor @Observable
final class PlaybackCoordinator {
    private let engine = PlaybackEngine()
    var player: AVPlayer? { engine.player }
    var currentItem: MediaItem? { engine.currentItem }
    var source: PlaybackSource? { engine.source }
    var seconds: Double { engine.seconds }
    var duration: Double { engine.duration }
    var bufferedRanges: [Range<Double>] { engine.bufferedRanges }
    var loading: Bool { engine.loading }
    var isPlaying: Bool { engine.isPlaying }
    var buffering: Bool { engine.buffering }
    var usingCompatibility: Bool { engine.usingCompatibility }
    var message: String? { engine.message }
    var progressMessage: String? { engine.progressMessage }
    var audioTracks: [PlayerTrack] { engine.audioTracks }
    var subtitleTracks: [PlayerTrack] { engine.subtitleTracks }
    var trackControlsTitle: String { audioTracks.isEmpty ? "Subtitles" : "Audio & subtitles" }
    var externalCaptions: Bool { engine.externalCaptions }
    var playbackRate: Double { engine.playbackRate }
    var selectedExternalSubtitleID: String? { engine.selectedExternalSubtitleID }
    var recoveringNetwork: Bool { engine.recoveringNetwork }
    var completed: Bool { engine.completed }
    var sleepDeadline: Date? { engine.sleepDeadline }
    var queue: MediaQueue { engine.queue }
    var presentation: PlayerPresentation { engine.presentation }
    var selectedAudioTrackID: String? { engine.selectedAudioTrackID }
    var selectedSubtitleTrackID: String? { engine.selectedSubtitleTrackID }
    var onCompleted: (@MainActor (MediaItem, String?) -> Void)? {
        get { engine.onCompleted }
        set { engine.onCompleted = newValue }
    }

    func play(_ item: MediaItem, client: ServerClient, store: ProgressSyncStore) async throws { PlaybackEngine.viewerActed(); try await engine.play(item, client: client, store: store) }
    func prepare(_ item: MediaItem, client: ServerClient) async throws { try await engine.prepare(item, client: client) }
    #if os(iOS)
    func playOffline(_ item: MediaItem, file: URL, downloadID: String, client: ServerClient, store: ProgressSyncStore,
                     preferences: PlaybackPreferences, subtitlePolicy: SubtitleChoicePolicy?) async throws {
        try await engine.playOffline(item, file: file, downloadID: downloadID, client: client, store: store,
                                     preferences: preferences, subtitlePolicy: subtitlePolicy)
    }
    #endif
    func seek(to seconds: Double) async throws { PlaybackEngine.viewerActed(); try await engine.seek(to: seconds) }
    func togglePlayback() { PlaybackEngine.viewerActed(); engine.togglePlayback() }
    func pause() { PlaybackEngine.viewerActed(); engine.pause() }
    func resume() { PlaybackEngine.viewerActed(); engine.resume() }
    func checkpoint() { engine.checkpoint() }
    func applyPreferences(_ preferences: PlaybackPreferences, preserveDeviceChoices: Bool = false) async throws {
        let effective: PlaybackPreferences
        if preserveDeviceChoices, let scope = engine.devicePreferencesScope { effective = DevicePlaybackChoices.load(scope: scope).apply(to: preferences) }
        else { effective = preferences }
        try await engine.applyPreferences(effective)
        if preserveDeviceChoices { return }
        engine.rememberChoices {
            $0.rate = preferences.rate
            $0.audioLanguage = preferences.audioLanguage; $0.audioTrack = preferences.audioTrack
            $0.subtitleLanguage = preferences.subtitleLanguage; $0.subtitleTrack = preferences.subtitleTrack
        }
    }
    func changeRate(_ rate: Double) async throws { try await engine.changeRate(rate) }
    func selectAudioTrack(id: String) throws { try engine.selectAudioTrack(id: id) }
    func selectSubtitleTrack(id: String?) async throws { try await engine.selectSubtitleTrack(id: id) }
    func setSleepTimer(deadline: Date?) throws { try engine.setSleepTimer(deadline: deadline) }
    func playQueue(_ items: [MediaItem], at index: Int, client: ServerClient, store: ProgressSyncStore) async throws { try await engine.playQueue(items, at: index, client: client, store: store) }
    func nextTrack() async throws { try await engine.nextTrack() }
    func previousTrack() async throws { try await engine.previousTrack() }
    func stop(clearQueue: Bool = true) { engine.stop(clearQueue: clearQueue) }
    static func isNetworkFailure(_ error: Error?, depth: Int = 0) -> Bool { PlaybackEngine.isNetworkFailure(error, depth: depth) }
    static func isFormatFailure(_ error: Error?, depth: Int = 0) -> Bool { PlaybackEngine.isFormatFailure(error, depth: depth) }
}

@MainActor @Observable
final class PlaybackEngine {
    var player: AVPlayer?
    var currentItem: MediaItem?
    var source: PlaybackSource?
    var seconds: Double = 0
    var duration: Double = 0
    var bufferedRanges: [Range<Double>] = []
    var loading = false
    var isPlaying = false
    var buffering = false
    var usingCompatibility = false
    var message: String?
    var progressMessage: String?
    var audioTracks: [PlayerTrack] = []
    var subtitleTracks: [PlayerTrack] = []
    var externalCaptions = false
    var playbackRate: Double = 1
    var selectedExternalSubtitleID: String?
    var recoveringNetwork = false
    var completed = false
    var sleepDeadline: Date?
    let queue = MediaQueue()
    let presentation = PlayerPresentation()
    @ObservationIgnored var onCompleted: (@MainActor (MediaItem, String?) -> Void)?

    @ObservationIgnored var transport = MediaTransport()
    @ObservationIgnored var generation = UUID()
    @ObservationIgnored var installation = UUID()
    @ObservationIgnored var client: ServerClient?
    @ObservationIgnored var store: ProgressSyncStore?
    @ObservationIgnored var writer: ProgressWriter?
    @ObservationIgnored var committedPosition: Double?
    @ObservationIgnored var timeline: MediaTimeline?
    @ObservationIgnored var preferences = PlaybackPreferences()
    @ObservationIgnored var subtitlePolicy: SubtitleChoicePolicy?
    @ObservationIgnored var devicePreferencesScope: String?
    @ObservationIgnored var observedAudioTrackID: String?
    @ObservationIgnored var observedSubtitleTrackID: String?
    @ObservationIgnored var timeObserver: Any?
    @ObservationIgnored var rateObservation: NSKeyValueObservation?
    @ObservationIgnored var monitoring: Task<Void, Never>?
    @ObservationIgnored var writing: Task<Void, Never>?
    @ObservationIgnored var notifications: [NSObjectProtocol] = []
    @ObservationIgnored var nowPlaying = NowPlayingController()
    @ObservationIgnored let artwork = ArtworkLoader()
    @ObservationIgnored var lastSaved: Double = -30
    @ObservationIgnored var audioOptions: [AVMediaSelectionOption] = []
    @ObservationIgnored var subtitleOptions: [AVMediaSelectionOption] = []
    @ObservationIgnored var audioGroup: AVMediaSelectionGroup?
    @ObservationIgnored var subtitleGroup: AVMediaSelectionGroup?
    @ObservationIgnored var resumeAfterInterruption = false
    @ObservationIgnored var endObserver: NSObjectProtocol?
    @ObservationIgnored var variantObserver: NSObjectProtocol?
    @ObservationIgnored var subtitleDocument: SubtitleDocument?
    @ObservationIgnored var subtitleGeneration = UUID()
    @ObservationIgnored var lastNowPlayingSecond = -1
    @ObservationIgnored var nativeIntent = NativePlaybackIntent()
    @ObservationIgnored var wantsPlayback = false
    @ObservationIgnored var networkRecoveries = 0
    @ObservationIgnored var networkStableSince: Date?
    @ObservationIgnored var recoveryPosition: Double?
    @ObservationIgnored var nativeRecoveryPosition: Double?
    @ObservationIgnored var playbackPreparation: PlaybackPreparation?
    @ObservationIgnored var playbackPreparationRequest: PlaybackPreparationRequest?

    init() {
        presentation.closedPictureInPicture = { [weak self] in self?.stop() }
    }

    func play(_ item: MediaItem, client: ServerClient, store: ProgressSyncStore, after episode: UUID? = nil) async throws {
        guard [.video, .music, .audiobook].contains(item.kind) else { throw ClientError.invalidInput("This title does not contain playable audio or video.") }
        try Task.checkCancellation()
        let scope = try await client.profileScope()
        try Task.checkCancellation()
        if let episode, episode != generation || !completed { throw CancellationError() }
        stop(clearQueue: item.kind != .music)
        let attempt = generation, started = ContinuousClock.now, installation = beginInstallation()
        devicePreferencesScope = scope
        self.client = client; self.store = store; currentItem = item; loading = true; wantsPlayback = true
        defer { if generation == attempt, self.installation == installation { loading = false } }
        do {
            let refresh = Task { [id = item.id] in (try? await client.item(id: id, policy: .reload)).flatMap { $0.id == id ? $0.progress : nil } }
            let prepared = try await preparedPlayback(for: item, client: client)
            let details = prepared.source
            try check(attempt, installation: installation)
            source = details; subtitlePolicy = details.subtitlePolicy
            #if os(tvOS)
            presentation.limitSubtitleLanguages(to: details.subtitlePickerLimited ? details.subtitleLanguage : nil)
            #endif
            preferences = DevicePlaybackChoices.load(scope: scope).apply(to: prepared.preferences)
            duration = details.duration
            writer = try ProgressWriter(itemID: item.id, expected: item.progress, refresh: refresh, client: client, store: store)
            let pending = try await store.pending().first { $0.itemID == item.id }
            try check(attempt, installation: installation)
            let start = pending.map { $0.progress.watched ? 0 : $0.progress.seconds } ?? details.start
            if pending?.progress.watched == true {
                playbackStartLog.info("operation=playback-start outcome=replay-completed-progress session=\(attempt.uuidString, privacy: .public)")
            }
            let preferCompatible = details.direct == nil || details.shouldPreferCompatibleOnAppleTV
            do { try await install(details: details, compatible: preferCompatible, at: start, attempt: attempt, installation: installation) }
            catch {
                try check(attempt, installation: installation)
                guard !preferCompatible, details.direct != nil, details.compatible != nil, Self.isFormatFailure(error) else { throw error }
                try await install(details: details, compatible: true, at: start, attempt: attempt, installation: installation)
            }
            try check(attempt, installation: installation)
            guard !completed else { return }
            nowPlaying.activate(item: item, coordinator: self)
            beginMonitoring(attempt: attempt)
            observeAudioSession()
            beginPlayback(since: started, session: attempt)
        } catch {
            if generation == attempt, self.installation == installation, !(error is CancellationError) { message = Self.playbackMessage(error); player?.pause() }
            throw error
        }
    }

    #if os(iOS)
    func playOffline(_ item: MediaItem, file: URL, downloadID: String, client: ServerClient, store: ProgressSyncStore,
                     preferences: PlaybackPreferences, subtitlePolicy: SubtitleChoicePolicy?) async throws {
        _ = try Input.hex(downloadID, count: 64)
        guard [.video, .music, .audiobook].contains(item.kind) else { throw ClientError.invalidInput("This download does not contain playable media.") }
        let scope = try await client.profileScope()
        try Task.checkCancellation()
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath().appendingPathComponent("kinosail-swift-offline")
        let expected = root.appendingPathComponent(scope).appendingPathComponent(downloadID + ".media")
        guard file == expected, file.isFileURL, file.resolvingSymlinksInPath().standardizedFileURL == expected.standardizedFileURL else { throw ClientError.invalidResponse }
        let preferences = DevicePlaybackChoices.load(scope: scope).apply(to: try PlaybackPreferences(preferences.json))
        stop()
        let attempt = generation
        let installation = beginInstallation()
        devicePreferencesScope = scope
        currentItem = item; self.client = client; self.store = store; self.preferences = preferences
        self.subtitlePolicy = subtitlePolicy; loading = true; wantsPlayback = true
        if preferences.audioEnhancementsEnabled {
            progressMessage = "Audio enhancements need a Server stream and aren’t applied to this download."
        }
        defer { if generation == attempt, self.installation == installation { loading = false } }
        do {
            writer = try ProgressWriter(itemID: item.id, expected: item.progress, client: client, store: store)
            let pending = try await store.pending().first { $0.itemID == item.id }
            try check(attempt, installation: installation)
            let position = pending?.progress.seconds ?? (item.progress.watched ? 0 : item.progress.seconds)
            try await installPlayer(url: file, item: item, position: position, attempt: attempt, installation: installation)
            try check(attempt, installation: installation)
            guard !completed else { return }
            nowPlaying.activate(item: item, coordinator: self)
            beginMonitoring(attempt: attempt); observeAudioSession()
            if nativeIntent.playing.withLock({ $0 }) ?? wantsPlayback { player?.play() }
        } catch {
            if generation == attempt, self.installation == installation, !(error is CancellationError) { message = Self.playbackMessage(error); player?.pause() }
            throw error
        }
    }
    #endif

    func stop(clearQueue: Bool = true) {
        saveProgress(watched: false)
        generation = UUID()
        wantsPlayback = false; recoveringNetwork = false; networkRecoveries = 0; networkStableSince = nil; recoveryPosition = nil
        monitoring?.cancel(); monitoring = nil
        player?.pause()
        removeTimeObserver()
        nativeIntent = NativePlaybackIntent(); nativeRecoveryPosition = nil
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        if let variantObserver { NotificationCenter.default.removeObserver(variantObserver); self.variantObserver = nil }
        nowPlaying.deactivate()
        presentation.clear()
        player = nil; currentItem = nil; source = nil; subtitlePolicy = nil; writer = nil; committedPosition = nil
        audioOptions = []; subtitleOptions = []; audioTracks = []; subtitleTracks = []
        audioGroup = nil; subtitleGroup = nil
        subtitleDocument = nil; subtitleGeneration = UUID(); externalCaptions = false; lastNowPlayingSecond = -1
        selectedExternalSubtitleID = nil; playbackRate = 1
        devicePreferencesScope = nil; observedAudioTrackID = nil; observedSubtitleTrackID = nil
        loading = false; isPlaying = false; buffering = false; message = nil; progressMessage = nil
        seconds = 0; duration = 0; bufferedRanges = []; lastSaved = -30; sleepDeadline = nil; completed = false; timeline = nil; usingCompatibility = false
        if clearQueue { queue.clear() }
        let previous = transport
        transport = MediaTransport()
        Task { await previous.close() }
    }

    func beginInstallation() -> UUID {
        installation = UUID()
        loading = true
        return installation
    }

    func check(_ attempt: UUID, installation: UUID) throws {
        try check(attempt)
        guard self.installation == installation else { throw CancellationError() }
    }

    func check(_ attempt: UUID) throws { try Task.checkCancellation(); guard attempt == generation else { throw CancellationError() } }


}
