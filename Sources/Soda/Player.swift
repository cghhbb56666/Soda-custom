import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Playback clock, split out of Player: position/duration/lyric
/// index change several times a second, and every view observing
/// Player used to re-render on each tick (the whole TabView and
/// every song row). Only the mini progress, scrubber and lyrics
/// observe the clock now.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var activeLyricIndex: Int?
    var stamp = Date()
}

/// Whether an asynchronous start may still apply its result.
/// Generation alone decides: the same song started again is a
/// newer start, and the older one's lyrics, seek, or install
/// must not land on top of it just because the song id matches.
enum StartGate {
    static func isCurrent(generation: Int,
                          currentGeneration: Int,
                          songID: String,
                          currentSongID: String?) -> Bool {
        generation == currentGeneration && currentSongID == songID
    }
}

/// One-shot completion box for a seek continuation. The seek
/// callback, a timeout, and task cancellation race to resume;
/// exactly the first one wins and the rest are ignored, so the
/// continuation always resumes and never resumes twice. A
/// resume that lands before the continuation is installed is
/// remembered and delivered on install.
final class SeekContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var finished = false
    private var result = false

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        if finished {
            let value = result
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func resume(returning value: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        result = value
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}

@MainActor
final class Player: ObservableObject {
    let clock = PlaybackClock()
    var position: Double {
        get { clock.position }
        set { clock.position = newValue; clock.stamp = Date() }
    }
    var duration: Double {
        get { clock.duration }
        set { if clock.duration != newValue { clock.duration = newValue } }
    }
    var activeLyricIndex: Int? {
        get { clock.activeLyricIndex }
        set { if clock.activeLyricIndex != newValue { clock.activeLyricIndex = newValue } }
    }
    static let shared = Player()
    @Published var current: Song?
    @Published var queue: [Song] = []
    /// Unified playback context (4.0): where the current queue
    /// came from. Every queue mutation refreshes it and the
    /// queueChanged event carries the same value.
    @Published private(set) var playbackContext =
        SodaPlaybackContext(source: "player")
    func contextSnapshot(source: String) -> SodaPlaybackContext {
        return SodaPlaybackContext(
            source: source, queueCount: queue.count,
            index: current.flatMap { song in
                queue.firstIndex { $0.id == song.id }
            } ?? -1,
            shuffle: shuffle, repeatOne: repeatOne)
    }
    @Published var isPlaying = false
    @Published var isLoading = false
    @Published var lyrics = SodaLyrics()
    @Published var lyricsLoading = false
    /// Manual lyric shift in seconds, stepped by 0.5 from
    /// Settings. Positive shows lines sooner. Applied in
    /// currentLyricTime / refreshActiveLyric, so highlight,
    /// scrolling, the word wipe and the lock-screen line all
    /// move together.
    @Published var lyricOffset: Double =
        UserDefaults.standard.double(forKey: "soda.lyricOffset")
    @Published var error: String? {
        didSet {
            if let error {
                SodaDiagnostics.shared.record(category: "播放", message: error)
            }
        }
    }
    @Published var shuffle = false {
        didSet {
            if shuffle { repeatOne = false }
            if shuffle != oldValue { clearPreparedNext() }
        }
    }
    @Published var eqPreset: EQPreset = EQPreset(rawValue: UserDefaults.standard.string(forKey: "eqPreset") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(eqPreset.rawValue, forKey: "eqPreset")
            if eqCustomName != nil {
                eqCustomName = nil
                UserDefaults.standard.removeObject(forKey: "eqCustomName")
            }
            eqState.set(eqPreset)
            // The tap is attached to every item from the start
            // (unity gains while off), so a preset switch only
            // moves the gain targets inside the running taps and
            // glides there. Rebuilding the item here re-resolved
            // the song and gapped the sound on every switch; the
            // prepared next deck carries its own tap on the same
            // state and picks the new preset up the same way.
        }
    }
    private let eqState = EQState()
    /// Name of the custom EQ curve in use, nil when a built-in
    /// preset drives the tap. Audio Lab writes through here so
    /// the running taps glide to the custom gains.
    @Published var eqCustomName: String? =
        UserDefaults.standard.string(forKey: "eqCustomName")
    @Published var eqCustomGains: [Double] =
        (UserDefaults.standard.array(forKey: "eqCustomGains") as? [Double])
        ?? [0, 0, 0, 0, 0]

    func applyCustomEQ(gains: [Double], name: String) {
        let clean = SodaEQPresetFile.sanitized(gains)
        eqCustomGains = clean
        eqCustomName = name
        UserDefaults.standard.set(clean, forKey: "eqCustomGains")
        UserDefaults.standard.set(name, forKey: "eqCustomName")
        eqState.set(gains: clean, makeup: 0.9)
    }

    func clearCustomEQ() {
        eqCustomName = nil
        UserDefaults.standard.removeObject(forKey: "eqCustomName")
        eqState.set(eqPreset)
    }
    @Published var repeatOne = false {
        didSet { if repeatOne { shuffle = false } }
    }
    /// Remote-command playback rate; 1 is normal speed.
    @Published var playbackRate: Double = 1
    private var seekTask: Task<Void, Never>?
    @Published var autoMix = UserDefaults.standard.bool(forKey: "autoMix") {
        didSet {
            UserDefaults.standard.set(autoMix, forKey: "autoMix")
            if !autoMix {
                cancelMix()
                // A staging download only serves the mix; a deck
                // already staged stays for the plain advance.
                if preparedNextPlayer == nil {
                    prepareTask?.cancel(); prepareTask = nil
                    if !mixing { preparedNextID = nil; plannedNextID = nil }
                }
            } else if preparedNextPlayer != nil, preparedFileURL == nil, !mixing {
                // Armed as a bare stream before AutoMix came on:
                // re-arm so the next song gets staged to a file.
                clearPreparedNext()
            }
        }
    }
    @Published var dynamicCover = UserDefaults.standard.object(forKey: "dynamicCover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(dynamicCover, forKey: "dynamicCover"); updateNowPlaying() }
    }
    /// Lock-screen / Control Center lyrics (default on): the
    /// system card title carries the line being sung. Off writes
    /// the song title back over the lyric title.
    @Published var lockLyrics = UserDefaults.standard.object(forKey: "lockLyrics") as? Bool
        ?? UserDefaults.standard.object(forKey: "islandLyrics") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(lockLyrics, forKey: "lockLyrics")
            publishedLyric = nil
            updateNowPlaying()
        }
    }
    @Published var volume: Float = 1 { didSet { applyVolume() } }
    /// Loudness leveling across platforms: each source masters at
    /// a slightly different level, so a fixed per-platform gain
    /// keeps switches from jumping. Applied on top of the user
    /// volume, never touches the EQ tap.
    @Published var loudnessNormalize = UserDefaults.standard.object(forKey: "loudnessNormalize") as? Bool ?? true {
        didSet { UserDefaults.standard.set(loudnessNormalize, forKey: "loudnessNormalize"); applyVolume() }
    }
    var effectiveVolume: Float {
        guard loudnessNormalize, let current else { return volume }
        return min(volume * SmartAudioEngine.loudnessGain(
            platform: current.platform), 1)
    }
    /// Smart Audio Engine 2.0: adaptive quality fallback,
    /// buffer depth, stall recovery and line-health learning.
    /// On by default; off restores the plain fixed-tier path.
    @Published var smartAudio = UserDefaults.standard.object(
        forKey: "smartAudioEngine") as? Bool ?? true {
        didSet { UserDefaults.standard.set(smartAudio, forKey: "smartAudioEngine") }
    }
    /// Tier the current item actually resolved at. The picked
    /// tier stays the ceiling in `quality`; a fallback start
    /// records its lower tier here so cache names stay honest.
    @Published private(set) var activeQuality: Quality = .master
    /// build184: 音质旁显示实际播放平台（如「母带 · QQ音乐」）。
    /// 按解析来源定，跨平台兜底时显示真正出声的平台；
    /// 来源不明时退回歌曲所属平台。
    @Published private(set) var activePlatformName: String?
    var qualityPlatformText: String {
        guard let activePlatformName, !activePlatformName.isEmpty
        else { return activeQuality.name }
        return "\(activeQuality.name) · \(activePlatformName)"
    }
    static func platformDisplayName(for song: Song) -> String {
        if song.handle.hasPrefix("plugin:") {
            let id = song.handle.split(separator: ":").dropFirst().first
                .map(String.init) ?? ""
            return platformDisplayName(pluginID: id)
                ?? platformDisplayName(kind: song.platform)
        }
        return platformDisplayName(kind: song.platform)
    }
    static func platformDisplayName(kind: Platform) -> String {
        switch kind {
        case .qq: return "QQ音乐"
        case .netease: return "网易云"
        case .kugou: return "酷狗"
        case .qishui: return "汽水"
        case .bodian: return "波点"
        case .kuwo: return "酷我"
        case .migu: return "咪咕"
        case .spotify: return "Spotify"
        case .youtube: return "YouTube"
        case .local: return "本地"
        }
    }
    static func platformDisplayName(pluginID: String) -> String? {
        switch pluginID.lowercased() {
        case "qq": return "QQ音乐"
        case "netease": return "网易云"
        case "kugou": return "酷狗"
        case "qishui": return "汽水"
        case "bodian": return "波点"
        case "kuwo": return "酷我"
        case "migu": return "咪咕"
        case "applemusic", "apple": return "Apple Music"
        case "spotify": return "Spotify"
        case "bilibili": return "B站"
        default: return nil
        }
    }
    static func platformDisplayName(source: String, song: Song) -> String {
        switch source {
        case "qq-vkey", "qq-public": return "QQ音乐"
        case "parser-wy": return "网易云"
        case "parser-kg": return "酷狗"
        case "parser-kw": return "酷我"
        case "qishui": return "汽水"
        case "migu": return "咪咕"
        case "bili": return "B站"
        case "local": return "本地"
        default: return platformDisplayName(for: song)
        }
    }
    func applyVolume() { av?.volume = effectiveVolume }
    // Sleep timer: either a deadline or stop after this song.
    @Published var sleepEndsAt: Date?
    @Published var sleepAfterCurrent = false
    private var sleepTask: Task<Void, Never>?
    var sleepLabel: String? {
        if sleepAfterCurrent { return "播完这首停" }
        if let sleepEndsAt {
            let mins = max(Int(ceil(sleepEndsAt.timeIntervalSinceNow / 60)), 0)
            return "约 \(mins) 分钟后停"
        }
        return nil
    }
    func setSleep(minutes: Int?) {
        sleepTask?.cancel(); sleepTask = nil
        sleepAfterCurrent = false
        guard let minutes else { sleepEndsAt = nil; return }
        let deadline = Date().addingTimeInterval(Double(minutes) * 60)
        sleepEndsAt = deadline
        sleepTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Double(minutes) * 60 * 1_000_000_000))
            guard !Task.isCancelled, let self, self.sleepEndsAt == deadline else { return }
            await self.fadeOutAndPause()
            self.sleepEndsAt = nil
        }
    }
    func setSleepAfterCurrent() {
        sleepTask?.cancel(); sleepTask = nil; sleepEndsAt = nil
        sleepAfterCurrent = true
    }
    func clearSleep() {
        sleepTask?.cancel(); sleepTask = nil; sleepEndsAt = nil; sleepAfterCurrent = false
    }
    private func fadeOutAndPause() async {
        guard let av, isPlaying else { return }
        let songID = current?.id
        let from = av.volume
        let steps = 50
        for step in 1...steps {
            // A song change mid-fade must not inherit the fade:
            // the new song keeps its volume and keeps playing.
            guard current?.id == songID, wantsPlay else { applyVolume(); return }
            av.volume = from * Float(1 - Double(step) / Double(steps))
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard current?.id == songID else { applyVolume(); return }
        cancelMix(advanceIfEnded: false); av.pause(); isPlaying = false; wantsPlay = false; isLoading = false
        applyVolume(); updateNowPlaying(); savePlaybackPosition(force: true)
    }
    @Published var quality: Quality = Quality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .master {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") }
    }
    /// Download tier, chosen separately from the playback tier.
    /// First run follows the playback tier so nothing changes
    /// until the listener picks a different download tier.
    @Published var downloadQuality: Quality = Quality(
        rawValue: UserDefaults.standard.string(forKey: "downloadQuality")
            ?? UserDefaults.standard.string(forKey: "quality") ?? "") ?? .master {
        didSet { UserDefaults.standard.set(downloadQuality.rawValue, forKey: "downloadQuality") }
    }
    /// Coda-style in-player quality switch: re-resolve the current
    /// song at the new tier and resume at the same position.
    func setQuality(_ new: Quality) {
        guard new != quality else { return }
        quality = new
        clearPreparedNext()
        guard let song = current, song.localFile == nil else { return }
        let now = av?.currentTime().seconds ?? position
        let resume = now.isFinite && now > 0 ? now : position
        let wasPlaying = isPlaying
        // The old item keeps sounding while the new tier
        // resolves; pausing first left a silent gap (and a
        // background kill) on every quality switch.
        Task { await start(song, resumeAt: resume, autoplay: wasPlaying, countPlay: false) }
    }
    var onPlay: ((Song) -> Void)?

    private var av: AVPlayer?
    private var fadePlayer: AVPlayer?
    private var mixing = false
    private var mixTask: Task<Void, Never>?
    /// The outgoing song reached its end while a mix was in
    /// flight. The end observer must not drop that signal: if
    /// the mix then aborts, nobody else would ever advance.
    private var mixOldEnded = false
    /// One mix attempt per song; a failed attempt falls back to
    /// the plain end-of-song advance instead of retrying on
    /// every time-observer tick.
    private var mixAttemptedFromID: String?
    private var mixGeneration = 0
    /// Incoming deck prepared well ahead of the tail:
    /// resolve and stage the next song
    /// while this one still has time left, so the handover
    /// never waits on the network. A mix only starts from a
    /// prepared, playable deck; otherwise the plain
    /// end-of-song advance owns the switch.
    private var preparedNextID: String?
    private var preparedNextItem: AVPlayerItem?
    private var preparedNextPlayer: AVPlayer?
    private var prepareTask: Task<Void, Never>?
    private var prepareFailedID: String?
    private var prepareFailedAt = Date.distantPast
    private var plannedNextID: String?
    /// Local file the prepared deck plays from, and the staged
    /// file the current deck is playing from. A paused network
    /// stream does not truly pre-buffer on iOS (readyToPlay is
    /// only metadata), so the seam waited on the network and
    /// paused; the next song is staged to a local file first.
    private var preparedFileURL: URL?
    private var activeStagedFileURL: URL?
    /// Stream-cache loaders behind the playing, prepared and
    /// fading decks. The asset keeps only a weak reference to
    /// its loader, so each deck's loader lives here for as long
    /// as that deck can be asked for bytes.
    private var currentLoader: StreamCacheLoader?
    private var preparedLoader: StreamCacheLoader?
    private var fadeLoader: StreamCacheLoader?
    private var observer: Any?
    private weak var observerPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    /// Play intent, separate from the player's instantaneous rate:
    /// a buffering stall drops rate to 0 but the listener never
    /// paused, so recovery and the UI must key off intent.
    private var wantsPlay = false
    private var wasPlayingBeforeInterruption = false
    private var interruptionBeganAt: Date?
    /// Bumped on every start so a slow resolve from an earlier tap
    /// (or a recovery) cannot install its item over a newer one.
    private var startGeneration = 0
    // Stall watchdog state.
    private var lastAdvancePosition: Double = -1
    private var lastAdvanceAt = Date()
    private var lastNudgeAt = Date.distantPast
    private var lastStallTickAt = Date()
    /// Independent stall watchdog. The periodic time observer
    /// only fires while playback time advances, so a watchdog
    /// driven from it goes silent exactly when a song stalls:
    /// no nudge, no re-resolve, and in the background the silent
    /// process is suspended and never comes back.
    private var stallWatchdogTimer: Timer?
    /// Background assertion held across a silent stall or a
    /// buffering start, released once position advances again.
    private var stallAssertion: UIBackgroundTaskIdentifier = .invalid
    private var stallAssertionAt = Date.distantPast
    private var consecutiveStartFailures = 0
    private var timeControlObservation: NSKeyValueObservation?
    private var recoveryAttempts = 0
    private var recovering = false
    /// A failure that lands while a recovery is already running
    /// (the new item dies during its lyric load) used to be
    /// dropped by the recovering guard, leaving the song dead
    /// with no event left to revive it. Queue it instead.
    private var pendingRecoveryCross: Bool?
    /// Where the last recovery resumed. Attempts are forgiven
    /// once playback has moved well past that point, so a few
    /// network hiccups early in a song cannot spend the whole
    /// budget and leave a later drop with no recovery left.
    private var recoveryResumePosition: Double = -1
    /// First sighting of a stream far shorter than the catalog
    /// length (a preview or truncated address). Confirmed over
    /// a few seconds before acting, so a duration estimate
    /// that is still settling cannot trigger a needless switch.
    private var shortStreamSeen: (songID: String, at: Date)?
    private var shortStreamRecoverySongID: String?
    /// True only while start() resolves/installs; the time observer
    /// must not publish the old item over the new song then. Stall
    /// buffering uses isLoading for the spinner instead, so the
    /// watchdog keeps ticking through a stall.
    private var starting = false
    private let resolver = NativeSourceProvider()
    private var artworkCache: [String: MPMediaItemArtwork] = [:]
    /// Cover side each cached artwork was built from, so a small
    /// peek never pins soft art and an HD cover is not re-rendered
    /// on every now-playing write.
    private var artworkCoverSide: [String: CGFloat] = [:]
    /// Now Playing session bound to the playing AVPlayer: the
    /// system surfaces (lock screen, Dynamic Island, animated
    /// artwork) associate with the app through it. Metadata and
    /// remote commands publish on the session's own centers;
    /// before a player exists (or if activation keeps failing on
    /// a re-signed install) the shared centers take over.
    private var nowPlayingSession: MPNowPlayingSession?
    private weak var boundAVPlayer: AVPlayer?
    private var sessionActivationInFlight = false
    private var lastSessionActivationAttempt = Date.distantPast
    private var infoCenter: MPNowPlayingInfoCenter {
        nowPlayingSession?.nowPlayingInfoCenter ?? .default()
    }
    private var commandCenter: MPRemoteCommandCenter {
        nowPlayingSession?.remoteCommandCenter ?? .shared()
    }
    private func attachSession(to player: AVPlayer) {
        if nowPlayingSession != nil, boundAVPlayer === player { return }
        removeRemoteTargets(from: commandCenter)
        let session = MPNowPlayingSession(players: [player])
        // We publish the full dictionary ourselves (elapsed,
        // artwork, animated artwork); the automatic publisher
        // would omit those.
        session.automaticallyPublishesNowPlayingInfo = false
        nowPlayingSession = session
        boundAVPlayer = player
        setupRemote()
        session.becomeActiveIfPossible { [weak self] success in
            Task { @MainActor in
                guard let self, !success, self.isPlaying else { return }
                self.reclaimSessionIfNeeded(whilePlaying: true)
            }
        }
        updateNowPlaying()
    }
    private func reclaimSessionIfNeeded(whilePlaying playing: Bool) {
        guard let session = nowPlayingSession, !session.isActive,
              !sessionActivationInFlight,
              Date().timeIntervalSince(lastSessionActivationAttempt) >= 2
        else { return }
        sessionActivationInFlight = true
        lastSessionActivationAttempt = Date()
        session.becomeActiveIfPossible { [weak self] success in
            Task { @MainActor in
                guard let self else { return }
                self.sessionActivationInFlight = false
                if !success, playing { self.fallBackToSharedCenters() }
            }
        }
    }
    private func fallBackToSharedCenters() {
        guard nowPlayingSession != nil else { return }
        removeRemoteTargets(from: commandCenter)
        nowPlayingSession = nil
        boundAVPlayer = nil
        setupRemote()
        updateNowPlaying()
    }
    private func removeRemoteTargets(from center: MPRemoteCommandCenter) {
        for command in [
            center.playCommand, center.pauseCommand,
            center.togglePlayPauseCommand, center.stopCommand,
            center.nextTrackCommand, center.previousTrackCommand,
            center.seekForwardCommand, center.seekBackwardCommand,
            center.changePlaybackPositionCommand,
            center.changePlaybackRateCommand,
            center.changeShuffleModeCommand,
            center.changeRepeatModeCommand, center.likeCommand,
        ] as [MPRemoteCommand] {
            command.removeTarget(nil)
        }
    }
    /// Animated-artwork entries per song, kept so every now-playing
    /// write carries the dynamic cover synchronously. Writing a
    /// fresh info dictionary without the animated keys first (then
    /// merging them back async) makes the system drop the dynamic
    /// cover and not pick it up again.
    private var animatedCache: [String: [String: Any]] = [:]
    /// Cover size the cached local entries were built from: a
    /// small peek must not pin a soft preview/video once the
    /// large cover lands.
    private var animatedCoverSide: [String: CGFloat] = [:]
    /// Real motion-cover entries per song, kept apart so a local
    /// rebuild never drops the matched video.
    private var motionCache: [String: [String: Any]] = [:]
    private var motionTask: Task<Void, Never>?
    private var motionLookupSongID: String?
    private func animatedID(for song: Song) -> String {
        let safeID = song.id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        // The cover itself is part of the identity: a song whose
        // cover was filled in later must not keep the old video.
        var hash: UInt64 = 5381
        for byte in (song.cover ?? "").utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return String(safeID) + "-" + String(hash, radix: 16)
    }
    private func animatedEntries(for song: Song, cover: UIImage) -> [String: Any] {
        let side = max(cover.size.width, cover.size.height)
        if let cached = animatedCache[song.id],
           (animatedCoverSide[song.id] ?? 0) >= side * 0.9 { return cached }
        guard dynamicCover, #available(iOS 26.0, *), DynamicCover.isSupported else { return [:] }
        let id = animatedID(for: song)
        let entries = DynamicCover.shared.entries(id: id, cover: cover)
        if animatedCache.count > 8 { animatedCache.removeAll(); animatedCoverSide.removeAll() }
        animatedCache[song.id] = entries
        animatedCoverSide[song.id] = side
        // Render both loop videos now, in the background, so the
        // system's video request hits a finished file instead of
        // waiting on (or timing out) a first-time render.
        if UIApplication.shared.applicationState == .active, side >= 720 {
            // build184: 1080 动态封面双视频渲染别跟切歌
            // 起播抢 CPU。等 6 秒，这首还在播才渲染；
            // 快速切歌时旧歌的渲染直接作废。
            let songID = song.id
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard let self, self.current?.id == songID,
                      self.dynamicCover,
                      UIApplication.shared.applicationState == .active
                else { return }
                DynamicCover.shared.prepare(id: id, cover: cover)
            }
        }
        return entries
    }
    /// Matches the real motion cover in the background and swaps
    /// it into the animated-artwork slot when found; the local
    /// slow-push stays until then and on every failure.
    private func startMotionLookup(for song: Song, cover: UIImage) {
        guard dynamicCover, #available(iOS 26.0, *),
              DynamicCover.isSupported,
              UIApplication.shared.applicationState == .active,
              motionLookupSongID != song.id,
              !song.album.isEmpty, !song.artist.isEmpty else { return }
        motionLookupSongID = song.id
        motionTask?.cancel()
        motionTask = Task { @MainActor [weak self] in
            // build184: 动态封面匹配（联网+导出）延后，
            // 不跟起播抢资源；切走就作废。
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled,
                  self.current?.id == song.id else { return }
            let store = MotionCoverStore.shared
            let found: URL?
            if let cached = store.cached(for: song) {
                found = cached
            } else {
                found = await store.video(for: song)
            }
            guard let found,
                  let prepared = await DynamicCover.shared.prepareMotionVideo(found)
            else { return }
            let preview = await DynamicCover.shared.previewImage(forVideo: prepared.url)
                ?? DynamicCover.cropped(cover, aspect: prepared.variant.aspect)
            guard !Task.isCancelled, self.current?.id == song.id,
                  self.dynamicCover,
                  let entry = DynamicCover.shared.motionEntry(
                    id: self.animatedID(for: song), preview: preview,
                    videoURL: prepared.url, variant: prepared.variant)
            else { return }
            if self.motionCache.count > 8 { self.motionCache.removeAll() }
            self.motionCache[song.id] = [prepared.variant.infoKey: entry]
            guard var info = self.infoCenter.nowPlayingInfo, !info.isEmpty else { return }
            info[prepared.variant.infoKey] = entry
            self.infoCenter.nowPlayingInfo = info
        }
    }
    private var publishedLyric: String?
    private var positionStamp = Date()
    private var lastPositionPublish: Double = -1
    private var lastProgressSave: Double = -1

    private struct SavedPlayback: Codable {
        var song: Song
        var queue: [Song]
        var position: Double
    }
    private static let savedPlaybackKey = "savedPlayback"
    private static let savedPositionKey = "savedPlaybackPosition"
    private static let savedPositionSongKey = "savedPlaybackPositionSongID"

    /// Persist the current song + queue (on track change) so the
    /// next launch restores exactly where playback left off.
    private func savePlaybackState() {
        guard let current else { return }
        let saved = SavedPlayback(song: current,
                                  queue: queue.isEmpty ? [current] : queue,
                                  position: position)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.savedPlaybackKey)
        }
        savePlaybackPosition(force: true)
    }
    /// Position alone, throttled while playing; forced on pause,
    /// seek, background and termination.
    private func savePlaybackPosition(force: Bool = false) {
        guard let current else { return }
        let now = av?.currentTime().seconds
        let value = (now?.isFinite == true && (now ?? 0) > 0) ? (now ?? position) : position
        guard force || abs(value - lastProgressSave) >= 2 else { return }
        lastProgressSave = value
        UserDefaults.standard.set(value, forKey: Self.savedPositionKey)
        UserDefaults.standard.set(current.id, forKey: Self.savedPositionSongKey)
    }
    private func restorePlaybackState() {
        guard let data = UserDefaults.standard.data(forKey: Self.savedPlaybackKey),
              let saved = try? JSONDecoder().decode(SavedPlayback.self, from: data)
        else { return }
        current = saved.song
        queue = saved.queue.isEmpty ? [saved.song] : saved.queue
        duration = Double(saved.song.durationMS) / 1000
        var restored = saved.position
        if UserDefaults.standard.string(forKey: Self.savedPositionSongKey) == saved.song.id {
            restored = UserDefaults.standard.double(forKey: Self.savedPositionKey)
        }
        if !restored.isFinite || restored < 0 { restored = 0 }
        if duration > 0 {
            // Finished (or nearly): start over next time.
            restored = restored >= duration - 2 ? 0 : min(restored, duration)
        }
        position = restored
        positionStamp = Date()
        lastPositionPublish = restored
        lastProgressSave = restored
        isPlaying = false
        updateNowPlaying()
        // Lyrics ready for the restored song without waiting for play.
        lyricsLoading = true
        let song = saved.song
        Task { @MainActor [weak self] in
            let loaded = await SearchService.lyrics(for: song)
            guard let self, self.current?.id == song.id, self.av == nil else { return }
            self.lyrics = loaded
            self.lyricsLoading = false
            self.refreshActiveLyric(at: self.position)
        }
    }

    /// Playback time for the lyric wipe, interpolated between the
    /// position publishes so the sung characters light smoothly.
    /// Includes the manual lyric offset.
    func currentLyricTime() -> Double {
        guard isPlaying else { return position + lyricOffset }
        let advanced = position + min(Date().timeIntervalSince(positionStamp), 0.6)
        let capped = duration > 0 ? min(advanced, duration) : advanced
        return capped + lyricOffset
    }

    /// `time` is raw playback position; the offset is added here
    /// so every caller (observer, seek, toggle) shifts together.
    private func refreshActiveLyric(at time: Double) {
        let index = lyrics.activeIndex(at: time + lyricOffset)
        if index != activeLyricIndex { activeLyricIndex = index }
    }

    func setLyricOffset(_ value: Double) {
        let stepped = (value * 2).rounded() / 2
        lyricOffset = min(max(stepped, -5), 5)
        UserDefaults.standard.set(lyricOffset, forKey: "soda.lyricOffset")
        refreshActiveLyric(at: position)
        publishLyricIfChanged()
    }

    /// Reload lyrics for the current song after a failed load.
    func retryLyrics() {
        guard let song = current, !lyricsLoading else { return }
        lyricsLoading = true
        Task { @MainActor [weak self] in
            let loaded = await SearchService.lyrics(for: song)
            guard let self, self.current?.id == song.id else { return }
            self.lyrics = loaded
            self.lyricsLoading = false
            self.refreshActiveLyric(at: self.position)
        }
    }

    /// Current lyric line for Control Center / lock screen,
    /// the system card's title is
    /// the line being sung and its subtitle carries the song
    /// ("title – artist"); the album slot stays the real album.
    /// No active line (or the toggle off) falls back to the song
    /// title/artist exactly as plain metadata publishes them.
    private func currentLyricLine() -> String? {
        guard lockLyrics,
              let index = lyrics.activeIndex(at: currentLyricTime()),
              lyrics.lines.indices.contains(index) else { return nil }
        let trimmed = lyrics.lines[index].text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    private func nowPlayingTitleArtist() -> (title: String, artist: String) {
        guard let current else { return ("", "") }
        guard let line = currentLyricLine() else {
            return (current.name, current.artist)
        }
        return (line, "\(current.name) – \(current.artist)")
    }
    private func publishLyricIfChanged() {
        let line = currentLyricLine()
        guard line != publishedLyric else { return }
        publishedLyric = line
        guard let current, var info = infoCenter.nowPlayingInfo, !info.isEmpty else {
            return
        }
        // Only title/artist are rewritten; elapsed, rate, artwork
        // and the real album title stay untouched.
        let formatted = nowPlayingTitleArtist()
        info[MPMediaItemPropertyTitle] = formatted.title
        info[MPMediaItemPropertyArtist] = formatted.artist
        info[MPMediaItemPropertyAlbumTitle] = current.album
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, duration > 0 ? min(position, duration) : position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playbackRate
        infoCenter.playbackState = isPlaying ? .playing : .paused
        infoCenter.nowPlayingInfo = info
    }

    init() {
        if eqCustomName != nil {
            eqState.set(gains: SodaEQPresetFile.sanitized(eqCustomGains), makeup: 0.9)
        } else {
            eqState.set(eqPreset)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        setupRemote()
        restorePlaybackState()
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.savePlaybackPosition(force: true)
                // Arm the assertion chain before any silent gap,
                // and drop heavy background work (motion-cover
                // matching/downloads, artwork caches) that gets
                // the process killed for memory while locked.
                if self.wantsPlay { self.holdStallAssertion() }
                self.motionTask?.cancel(); self.motionTask = nil
                self.motionLookupSongID = nil
                if let id = self.current?.id {
                    self.artworkCache = self.artworkCache.filter { $0.key == id }
                } else { self.artworkCache.removeAll() }
                CoverCache.shared.clearMemory()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Woke up paused although intent is to play
                // (suspended during a stall): resume now.
                if self.wantsPlay, self.interruptionBeganAt == nil,
                   self.av != nil, self.av?.rate == 0, !self.starting {
                    self.recoverAudio(); self.playAtRate(); self.holdStallAssertion()
                    self.isPlaying = true
                    self.lastAdvancePosition = self.position; self.lastAdvanceAt = Date(); self.lastStallTickAt = Date()
                }
                self.updateNowPlaying()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.savePlaybackPosition(force: true) }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.artworkCache.removeAll()
                CoverCache.shared.clearMemory()
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            Task { @MainActor in
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.wantsPlay
                    self.interruptionBeganAt = Date()
                    self.cancelMix(advanceIfEnded: false)
                    self.av?.pause()
                    self.isPlaying = false
                    self.updateNowPlaying()
                case .ended:
                    // A short interruption (notification sound)
                    // often ends without shouldResume; treating
                    // that as a permanent pause killed background
                    // playback after the first alert.
                    self.interruptionBeganAt = nil
                    // Resume whenever playback was on before the
                    // interruption and the listener did not pause
                    // during it. Gating on shouldResume (or on a
                    // short duration) left long interruptions --
                    // another app's audio, a call -- paused forever.
                    if self.wasPlayingBeforeInterruption, self.wantsPlay {
                        self.recoverAudio()
                        self.lastAdvancePosition = self.position; self.lastAdvanceAt = Date(); self.lastStallTickAt = Date()
                        self.playAtRate(); self.holdStallAssertion()
                        self.isPlaying = true
                    } else {
                        self.isPlaying = false
                    }
                    self.updateNowPlaying()
                    self.wasPlayingBeforeInterruption = false
                @unknown default:
                    break
                }
            }
        }
        // Media server restart leaves the player silently dead
        // while still claiming to play: rebuild the item at the
        // saved position once it is back.
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let song = self.current, self.av != nil else { return }
                let resume = self.position, wasPlaying = self.wantsPlay
                self.av = nil
                await self.start(song, resumeAt: resume, autoplay: wasPlaying, countPlay: false, loadLyrics: false, fresh: true)
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                guard let self, self.wantsPlay else { return }
                self.wantsPlay = false
                self.cancelMix(advanceIfEnded: false)
                self.av?.pause()
                self.isPlaying = false
                self.isLoading = false
                self.savePlaybackPosition(force: true)
                self.updateNowPlaying()
            }
        }
        startStallWatchdog()
    }

    /// Replace the queue outside play() (radio refill / exit):
    /// same queueChanged record as every other queue mutation,
    /// so the event stream sees the whole queue history.
    func setQueue(_ songs: [Song], source: String) {
        queue = songs
        playbackContext = contextSnapshot(source: source)
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "\(songs.count)",
                                     source: source,
                                     context: playbackContext)
        savePlaybackState()
    }

    func play(_ song: Song, in list: [Song], source: String = "player") {
        queue = list.isEmpty ? [song] : list
        playbackContext = SodaPlaybackContext(
            source: source, queueCount: queue.count,
            index: queue.firstIndex { $0.id == song.id } ?? -1,
            shuffle: shuffle, repeatOne: repeatOne)
        SodaEventStore.shared.record(.queueChanged, song: song,
                                     detail: "\(queue.count)",
                                     source: source,
                                     context: playbackContext)
        // A manual tap clears failure memory: negative
        // entries and host cooldowns from an old outage must
        // not refuse a line that has recovered.
        resolver.clearFailureMemory()
        Task { await start(song) }
    }

    /// Insert right after the current track.
    func playNext(_ song: Song) {
        queue.removeAll { $0.id == song.id }
        if let i = queue.firstIndex(where: { $0.id == current?.id }) {
            queue.insert(song, at: i + 1)
        } else { queue.insert(song, at: 0) }
        SodaEventStore.shared.record(.queueChanged, song: song,
                                     detail: "playNext", source: "player")
        clearPreparedNext()
        savePlaybackState()
    }

    func moveQueue(from offsets: IndexSet, to destination: Int) {
        let valid = IndexSet(offsets.filter { queue.indices.contains($0) })
        guard !valid.isEmpty else { return }
        queue.move(fromOffsets: valid,
                   toOffset: min(max(destination, 0), queue.count))
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "move", source: "player")
        clearPreparedNext()
        savePlaybackState()
    }

    func removeFromQueue(at offsets: IndexSet) {
        for i in offsets.sorted(by: >)
        where queue.indices.contains(i) && queue[i].id != current?.id {
            queue.remove(at: i)
        }
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "remove", source: "player")
        clearPreparedNext()
        savePlaybackState()
    }

    /// Clear everything after / around the playing song. The
    /// current song keeps playing and stays as the only entry;
    /// stopping playback is the pause button's job, not this one.
    func clearQueue() {
        if let current, queue.contains(where: { $0.id == current.id }) {
            queue = [current]
        } else {
            queue = []
        }
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "clear", source: "player")
        clearPreparedNext()
        savePlaybackState()
    }

    /// One-tap source switch: same song from another platform,
    /// tight matching with version markers excluded.
    func switchSource(_ target: Song? = nil, in list: [Song]? = nil) {
        guard let song = target ?? current, song.localFile == nil else { return }
        if let list, !list.isEmpty { queue = list }
        let sameSong = song.id == current?.id
        let resume = sameSong ? position : 0
        error = nil
        resolver.clearFailureMemory()
        Task { await start(song, resumeAt: resume, autoplay: sameSong ? wantsPlay : true,
                           countPlay: false, loadLyrics: !sameSong, crossOnly: true) }
    }

    /// Build the item for a resolved address. A remote address
    /// plays through the stream cache: bytes land in a local
    /// file as they arrive, so the song sounds immediately,
    /// replays from disk once complete, and a network drop
    /// resumes from cached bytes instead of going silent.
    /// The returned loader must be retained by the caller.
    private func makeItem(url: URL, song: Song, bypassCache: Bool = false, tier: Quality? = nil) -> (item: AVPlayerItem, loader: StreamCacheLoader?) {
        let tier = tier ?? activeQuality
        if url.isFileURL {
            return (AVPlayerItem(url: url), nil)
        }
        // Recovery must not be handed the cached file it is
        // recovering from: a truncated stream marked complete
        // replayed and died at the same spot every attempt.
        if !bypassCache,
           let cached = StreamCache.completeFile(songID: song.id, tier: tier.rawValue) {
            return (AVPlayerItem(url: cached), nil)
        }
        let loader = StreamCacheLoader(remoteURL: url, songID: song.id, tier: tier.rawValue,
                                       discardExisting: bypassCache)
        let item = AVPlayerItem(asset: loader.makeAsset())
        // build176: 起播先小缓冲快出声（5 秒），出声后
        // watch() 把目标涨到 30 秒深缓冲。build171 的 3 秒
        // 薄缓冲整首歌都只有 3 秒垫子，网络一抖就卡；
        // 音质档位不变、不降音质。
        item.preferredForwardBufferDuration = 5
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        return (item, loader)
    }
    private func configure(_ player: AVPlayer) {
        player.automaticallyWaitsToMinimizeStalling = true // build176: 恢复等缓冲——false 时缓冲一空 rate 掉 0 且不自动续播，播放中卡住不动；起播快靠 5 秒小缓冲，不靠关这个
        player.volume = effectiveVolume
    }

    /// Keep the process alive across a silent gap (resolving the
    /// next song at the seam, recovering a dropped stream).
    /// Background audio only protects an app that is actually
    /// sounding; with nothing playing while the next address
    /// resolves, iOS suspends the app and playback never resumes.
    private func beginBackgroundAssertion() -> UIBackgroundTaskIdentifier {
        var identifier: UIBackgroundTaskIdentifier = .invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: "soda-playback") {
            UIApplication.shared.endBackgroundTask(identifier)
        }
        return identifier
    }
    private func endBackgroundAssertion(_ identifier: UIBackgroundTaskIdentifier) {
        if identifier != .invalid {
            UIApplication.shared.endBackgroundTask(identifier)
        }
    }

    private func start(_ song: Song, resumeAt: Double = 0, autoplay: Bool = true, countPlay: Bool = true, loadLyrics: Bool? = nil, fresh: Bool = false, crossOnly: Bool = false, qualityOverride: Quality? = nil, fallbackStep: Int = 0, nativeFallbackDone: Bool = false) async {
        let startQuality = qualityOverride ?? quality
        guard !Task.isCancelled else { return }
        let backgroundAssertion = beginBackgroundAssertion()
        defer { endBackgroundAssertion(backgroundAssertion) }
        cancelMix(advanceIfEnded: false)
        // build176: 切歌优先——后台预解析立刻让路，
        // 不跟正在起播的歌抢插件/网络（切歌更卡的来源之一）。
        // build190: 例外是正切到预解析中的那首——取消了
        // 它就得从头再问一遍插件/线路。留着它跑完进缓存，
        // 本次解析靠在途共享（插件）/ResolveGate（原生）
        // 直接接上同一趟解析。
        if !prefetchTargetIDs.contains(song.id) {
            prefetchTask?.cancel(); prefetchTask = nil
            prefetchTargetIDs = []
            prefetchGeneration += 1
        }
        if preparedNextID != song.id {
            clearPreparedNext()
        } else if preparedNextPlayer == nil {
            // Still staging when the seam arrived: the plain
            // stream path owns this start, the staging download
            // must not install a deck for the song now playing.
            clearPreparedNext()
        }
        if song.id != current?.id {
            activeStagedFileURL = nil
            cleanupStagedFiles()
        }
        mixAttemptedFromID = nil
        startGeneration += 1
        let generation = startGeneration
        // Every asynchronous boundary below re-checks this
        // before touching shared state: a superseded start
        // (even of the same song) must never install its item,
        // seek, lyrics, or error over the newer start.
        let isCurrentStart = { [weak self] in
            guard let self else { return false }
            return StartGate.isCurrent(
                generation: generation,
                currentGeneration: self.startGeneration,
                songID: song.id,
                currentSongID: self.current?.id)
        }
        wantsPlay = autoplay
        starting = true
        activeQuality = startQuality
        activePlatformName = Self.platformDisplayName(for: song)
        if countPlay {
            recoveryAttempts = 0; recoveryResumePosition = -1
            shortStreamSeen = nil; shortStreamRecoverySongID = nil
        }
        lastAdvancePosition = resumeAt; lastAdvanceAt = Date()
        current = song; isLoading = true; error = nil; position = resumeAt; positionStamp = Date(); lastPositionPublish = resumeAt
        duration = Double(song.durationMS) / 1000
        savePlaybackState()
        if loadLyrics ?? countPlay { lyrics = SodaLyrics(); lyricsLoading = true; activeLyricIndex = nil; publishedLyric = nil }
        do {
            // A prepared incoming deck (AutoMix / gapless) is
            // already resolved and buffered: hand over to it
            // directly instead of resolving again at the tail.
            if !fresh, !crossOnly, resumeAt == 0, startQuality == quality,
               preparedNextID == song.id, let preparedItem = preparedNextItem,
               let preparedPlayer = preparedNextPlayer, preparedItem.status != .failed {
                preparedNextID = nil; preparedNextItem = nil; preparedNextPlayer = nil
                plannedNextID = nil
                currentLoader?.invalidate()
                currentLoader = preparedLoader; preparedLoader = nil
                activeStagedFileURL = preparedFileURL; preparedFileURL = nil
                cleanupStagedFiles()
                av?.pause()
                av = preparedPlayer
                attachSession(to: preparedPlayer)
                configure(preparedPlayer)
                if autoplay { playAtRate(); holdStallAssertion() }
                isPlaying = autoplay; isLoading = preparedItem.status != .readyToPlay; starting = false
                lastAdvancePosition = 0; lastAdvanceAt = Date(); lastStallTickAt = Date()
                if countPlay { onPlay?(song) }
                watch(preparedItem)
                updateNowPlaying()
                savePlaybackPosition(force: true)
                if loadLyrics ?? countPlay {
                    let loaded = await SearchService.lyrics(for: song)
                    guard isCurrentStart() else { return }
                    lyrics = loaded; lyricsLoading = false
                    refreshActiveLyric(at: position)
                    updateNowPlaying(); publishLyricIfChanged()
                }
                return
            }
            // A song already complete in the stream cache plays
            // straight from disk, no resolve and no network.
            // Recovery paths (fresh / crossOnly) bypass it: they
            // exist because the current address or file failed.
            let url: URL
            let resolveStarted = Date()
            if !fresh, !crossOnly, song.localFile == nil,
               let cached = StreamCache.completeFile(songID: song.id, tier: startQuality.rawValue) {
                url = cached
            } else if crossOnly {
                let stream = try await resolver.resolveCrossDetailed(
                    song: song, token: startQuality.rawValue)
                url = stream.url
                activePlatformName = Self.platformDisplayName(
                    source: stream.source, song: song)
                // The badge shows the tier that actually
                // arrived, never the tier that was asked for.
                if let actual = Quality(rawValue: stream.actualToken),
                   actual != startQuality {
                    activeQuality = actual
                }
            } else {
                let stream = try await resolver.resolveDetailed(
                    song: song, token: startQuality.rawValue, fresh: fresh)
                url = stream.url
                activePlatformName = Self.platformDisplayName(
                    source: stream.source, song: song)
                if let actual = Quality(rawValue: stream.actualToken),
                   actual != startQuality {
                    activeQuality = actual
                }
            }
            if smartAudio, song.localFile == nil {
                LineHealthStore.shared.record(
                    line: song.platform.rawValue, success: true,
                    latencyMS: Date().timeIntervalSince(resolveStarted) * 1000)
            }
            guard isCurrentStart() else { return }
            // Sound immediately through the stream cache; the
            // old song kept playing while this resolved, and
            // bytes land on disk as they arrive. Waiting for a
            // whole download first made every tap sit silent.
            let playURL = url
            if fresh || crossOnly {
                // Stop the old loader before its cache file is
                // discarded: left running, it would write old
                // bytes into the new file at old offsets.
                currentLoader?.invalidate(); currentLoader = nil
            }
            var made = makeItem(url: playURL, song: song, bypassCache: fresh || crossOnly, tier: startQuality)
            var item = made.item
            await applyEQ(to: item)
            guard isCurrentStart() else { made.loader?.invalidate(); return }
            // A local file that fails to load with the EQ tap
            // attached (hi-res / odd channel layouts) retries
            // plain instead of reporting a dead song.
            if playURL.isFileURL {
                for _ in 0..<20 {
                    if item.status != .unknown { break }
                    if !isCurrentStart() { break }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                guard isCurrentStart() else { made.loader?.invalidate(); return }
                if item.status == .failed {
                    made.loader?.invalidate()
                    made = makeItem(url: playURL, song: song, bypassCache: fresh || crossOnly, tier: startQuality)
                    item = made.item
                    item.audioMix = nil
                }
            }
            currentLoader?.invalidate()
            currentLoader = made.loader
            var pruneKeep = Set([made.loader?.cacheFileName,
                                 preparedLoader?.cacheFileName,
                                 fadeLoader?.cacheFileName].compactMap { $0 })
            if playURL.deletingLastPathComponent().path
                == StreamCache.directory.path {
                pruneKeep.insert(playURL.lastPathComponent)
            }
            StreamCache.prune(keep: pruneKeep)
            if let av { av.replaceCurrentItem(with: item) } else { av = AVPlayer(playerItem: item) }
            if let av { attachSession(to: av); configure(av) }
            if resumeAt > 0, let player = av {
                let sought = await seekPrecise(player: player, item: item,
                                               to: resumeAt,
                                               generation: generation)
                guard isCurrentStart(), av === player,
                      player.currentItem === item else { return }
                if sought {
                    position = resumeAt
                } else {
                    let actual = player.currentTime().seconds
                    if actual.isFinite { position = actual }
                }
            }
            if autoplay { playAtRate(); holdStallAssertion() }
            consecutiveStartFailures = 0
            isPlaying = autoplay; isLoading = false; starting = false
            lastAdvancePosition = resumeAt; lastAdvanceAt = Date(); lastStallTickAt = Date()
            if countPlay { onPlay?(song) }
            watch(item)
            updateNowPlaying()
            savePlaybackPosition(force: true)
            // Local songs imported before enrichment existed get
            // their cover / album / artist filled on first play.
            var effectiveSong = song
            if song.localFile != nil {
                let enriched = await SearchService.enrichLocal(song)
                guard isCurrentStart() else { return }
                if enriched != song {
                    effectiveSong = enriched
                    current = enriched
                    Library.shared.updateDownload(enriched)
                    updateNowPlaying()
                }
            }
            if loadLyrics ?? countPlay {
                let loaded = await SearchService.lyrics(for: effectiveSong)
                guard isCurrentStart() else { return }
                lyrics = loaded; lyricsLoading = false
                refreshActiveLyric(at: position)
                updateNowPlaying(); publishLyricIfChanged()
            }
        } catch {
            guard isCurrentStart(), !Task.isCancelled else { return }
            if smartAudio, song.localFile == nil {
                LineHealthStore.shared.record(
                    line: song.platform.rawValue, success: false,
                    latencyMS: nil)
                // Smart fallback ladder: fresh address at the
                // picked tier first (a cached address can be
                // dead on arrival), then each lower tier. A
                // lower tier that plays always beats reporting
                // a dead song at the picked tier.
                // Deduplicated ladder: master / Hi-Res /
                // lossless ask the lines for the same stream,
                // so the whole chain runs once per real tier,
                // then 320k, then 128k.
                let ladder = SmartAudioEngine.fallbackLadder(from: quality)
                let nextStep = fresh ? fallbackStep + 1 : fallbackStep
                if nextStep < ladder.count {
                    await start(song, resumeAt: resumeAt, autoplay: autoplay,
                                countPlay: countPlay, loadLyrics: loadLyrics,
                                fresh: true, crossOnly: crossOnly,
                                qualityOverride: ladder[nextStep],
                                fallbackStep: nextStep,
                                nativeFallbackDone: nativeFallbackDone)
                    return
                }
                // Same-song lines exhausted at the last tier:
                // one final fresh attempt on the song's own
                // line before reporting failure.
                if crossOnly, !nativeFallbackDone, song.localFile == nil {
                    await start(song, resumeAt: resumeAt, autoplay: autoplay,
                                countPlay: countPlay, loadLyrics: loadLyrics,
                                fresh: true, crossOnly: false,
                                qualityOverride: ladder.last,
                                fallbackStep: ladder.count - 1,
                                nativeFallbackDone: true)
                    return
                }
            } else {
                // One silent fresh retry: a cached address can be dead
                // on arrival, and that must not read as a dead song.
                if !fresh, !crossOnly, song.localFile == nil {
                    await start(song, resumeAt: resumeAt, autoplay: autoplay, countPlay: countPlay, loadLyrics: loadLyrics, fresh: true)
                    return
                }
                // A same-song recovery that finds nothing must not
                // strand the song: fall back to a fresh address on
                // its own line before reporting failure.
                if crossOnly, song.localFile == nil {
                    await start(song, resumeAt: resumeAt, autoplay: autoplay, countPlay: countPlay, loadLyrics: loadLyrics, fresh: true)
                    return
                }
            }
            consecutiveStartFailures += 1
            // A dead song must not strand background playback
            // paused on an error nobody sees: skip it. Only a
            // queue that keeps failing (or nowhere to go) stops.
            if autoplay, queue.count > 1, !repeatOne,
               consecutiveStartFailures < min(queue.count, 5) {
                starting = false
                next(auto: true)
                return
            }
            isLoading = false; isPlaying = false; wantsPlay = false; lyricsLoading = false; starting = false
            endStallAssertion()
            self.error = "播放失败：\(error.localizedDescription)"
        }
    }

    /// Seek the exact player/item pair this start installed.
    /// The old version sought whatever `av` happened to hold
    /// (a newer song, after a superseding start) and, when
    /// `av` was nil, never resumed its continuation at all,
    /// hanging the start forever. Now the pair and the start
    /// generation are re-checked at every boundary, the
    /// continuation is resumed exactly once by whichever of
    /// callback, timeout, or cancellation lands first, and
    /// the result says whether the seek actually landed.
    private func seekPrecise(player: AVPlayer, item: AVPlayerItem,
                             to seconds: Double,
                             generation: Int) async -> Bool {
        guard seconds.isFinite, seconds >= 0 else { return false }
        func stillBound() -> Bool {
            !Task.isCancelled
                && generation == startGeneration
                && av === player
                && player.currentItem === item
        }
        for _ in 0..<50 {
            if item.status == .readyToPlay { break }
            if item.status == .failed { return false }
            guard stillBound() else { return false }
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch {
                return false
            }
        }
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        for _ in 0..<3 {
            guard stillBound() else { return false }
            let ok = await seekOnce(player: player, item: item, to: target)
            guard stillBound() else { return false }
            let now = player.currentTime().seconds
            if ok && now.isFinite && abs(now - seconds) < 1.5 { return true }
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
            } catch {
                return false
            }
        }
        return false
    }

    /// One seek attempt whose continuation cannot hang: a
    /// missing callback is covered by the timeout, a cancelled
    /// task resumes immediately, and a superseded item is
    /// never sought in the first place.
    private func seekOnce(player: AVPlayer, item: AVPlayerItem,
                          to target: CMTime) async -> Bool {
        let box = SeekContinuationBox()
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            box.resume(returning: false)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.install(continuation)
                guard !box.isFinished else {
                    timeout.cancel()
                    return
                }
                guard player.currentItem === item else {
                    timeout.cancel()
                    box.resume(returning: false)
                    return
                }
                player.seek(to: target, toleranceBefore: .zero,
                            toleranceAfter: .zero) { finished in
                    timeout.cancel()
                    box.resume(returning: finished)
                }
            }
        } onCancel: {
            timeout.cancel()
            box.resume(returning: false)
        }
    }
    private func applyEQ(to item: AVPlayerItem) async {
        // Always attach the tap, even when off (unity gains):
        // switching presets mid-song then only moves gain
        // targets inside the running tap. Attaching or
        // detaching an audioMix mid-playback rebuilds the
        // audio chain and gaps the sound.
        await AudioEQ.attach(to: item, state: eqState)
    }
    private func watch(_ item: AVPlayerItem) {
        if let observer { observerPlayer?.removeTimeObserver(observer) }
        observerPlayer = av
        observer = av?.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self, weak item] time in
            Task { @MainActor in
                guard let self, !self.starting, let item, self.av?.currentItem === item else { return }
                let now = time.seconds.isFinite ? time.seconds : 0
                // The lyric cursor follows at observer rate; the
                // published position (and the page it re-renders)
                // stays on its half-second cadence.
                self.refreshActiveLyric(at: now)
                if abs(now - self.lastPositionPublish) >= 0.45 || now < self.lastPositionPublish {
                    self.position = now
                    self.positionStamp = Date()
                    self.lastPositionPublish = now
                }
                if let d = self.av?.currentItem?.duration.seconds, d.isFinite, d > 0 {
                    // A stream can report a wildly wrong duration
                    // (remaining time then reads nonsense); the
                    // catalog length wins unless they roughly agree.
                    let catalog = Double(self.current?.durationMS ?? 0) / 1000
                    if catalog <= 0 || abs(d - catalog) <= max(10, catalog * 0.1) {
                        self.duration = d
                    } else {
                        self.duration = catalog
                    }
                    // A stream far shorter than the catalog song
                    // is a preview or truncated address: left
                    // alone it "ends" halfway and the queue
                    // cuts to the next track. Catch it while
                    // there is still song left and re-resolve
                    // through the same-song lines instead.
                    if catalog > 60, d < catalog - 20, d < catalog * 0.8,
                       now >= 2, now < d - 3, self.wantsPlay,
                       !self.recovering, !self.mixing,
                       self.current?.localFile == nil,
                       let songID = self.current?.id,
                       self.shortStreamRecoverySongID != songID {
                        if let seen = self.shortStreamSeen, seen.songID == songID {
                            if Date().timeIntervalSince(seen.at) >= 3 {
                                self.shortStreamSeen = nil
                                self.shortStreamRecoverySongID = songID
                                self.recoverPlayback(reason: nil, cross: true)
                            }
                        } else {
                            self.shortStreamSeen = (songID, Date())
                        }
                    } else if self.shortStreamSeen != nil {
                        self.shortStreamSeen = nil
                    }
                }
                if self.recoveryAttempts > 0, self.recoveryResumePosition >= 0,
                   now >= self.recoveryResumePosition + 15 {
                    self.recoveryAttempts = 0
                    self.recoveryResumePosition = -1
                }
                // Intent, not instantaneous rate: a stall zeroes
                // the rate, and flipping isPlaying there made the
                // UI (and every isPlaying gate) treat a buffering
                // song as paused.
                if self.isPlaying != self.wantsPlay { self.isPlaying = self.wantsPlay }
                if (self.duration > 0 && abs(self.duration - self.publishedDuration) > 0.5)
                    || self.publishedPlaying != self.isPlaying {
                    self.publishProgress()
                }
                self.publishLyricIfChanged()
                self.savePlaybackPosition()
                // build176: 已经出声了就把前向缓冲目标涨到
                // 30 秒，让 StreamCache 提前多下，网络抖动
                // 有垫子，不再播着播着就卡。
                if now > 0.5, item.preferredForwardBufferDuration < 30 {
                    item.preferredForwardBufferDuration = 30
                }
                self.maybePrepareNext()
                self.maybeBeginMix()
                self.maybePrefetchNext()
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item, !self.starting else { return }
                // During a mix the handoff owns the advance, but
                // record the end: an aborted mix must still move
                // to the next song instead of sitting in silence.
                if self.mixing { self.mixOldEnded = true; return }
                // A truncated or preview stream reaches its own
                // end halfway through the catalog song. That is a
                // dropped stream, not a finished song: re-resolve
                // and resume here instead of cutting to the next
                // track. Only after recovery is exhausted does
                // the queue move on, so background playback does
                // not sit dead on a song that will not complete.
                let rawEndedAt = item.currentTime().seconds
                let endedAt = rawEndedAt.isFinite ? max(rawEndedAt, self.position) : self.position
                let catalog = Double(self.current?.durationMS ?? 0) / 1000
                if catalog > 0,
                   catalog - endedAt > 15, endedAt < catalog * 0.92 {
                    if self.recoveryAttempts < 3 {
                        self.recoverPlayback(reason: nil)
                    } else {
                        self.next(auto: true)
                    }
                    return
                }
                self.next(auto: true)
            }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self, weak item] note in
            let reason = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item, self.mixing != true, !self.starting else { return }
                // The address died in the player (403 / expired
                // token): evict it from the resolve cache so
                // recovery cannot be handed the same corpse.
                if let song = self.current {
                    self.resolver.invalidateCache(song: song)
                }
                // A mid-song drop (expired address, dead CDN node)
                // re-resolves fresh and resumes at the same spot;
                // only exhausted attempts surface as an error.
                self.recoverPlayback(reason: reason)
            }
        }
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        stallObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item, self.wantsPlay else { return }
                self.isLoading = true
                self.playAtRate()
            }
        }
        timeControlObservation?.invalidate()
        timeControlObservation = av?.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in
                guard let self, self.wantsPlay else { return }
                if status == .waitingToPlayAtSpecifiedRate {
                    self.isLoading = true
                    self.holdStallAssertion()
                } else if status == .playing {
                    self.isLoading = false
                }
            }
        }
        statusObservation?.invalidate()
        // .initial matters after a mix handoff: an item that
        // already failed during the fade would otherwise never
        // report, and playback would sit dead on the new song.
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] observed, _ in
            guard observed.status == .failed else { return }
            let reason = observed.error?.localizedDescription
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item, self.mixing != true, !self.starting else { return }
                if let song = self.current {
                    self.resolver.invalidateCache(song: song)
                }
                self.recoverPlayback(reason: reason)
            }
        }
    }

    private func startStallWatchdog() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.stallWatchdogTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        stallWatchdogTimer = timer
    }
    private func stallWatchdogTick() {
        // The assertion bridges silent gaps only. Renewing it
        // every twenty seconds for a whole song, while audio is
        // already sounding and protecting the process, is the
        // kind of background-task abuse that ends with the
        // process being killed anyway.
        if wantsPlay, starting || recovering || mixing
            || (av?.rate ?? 0) == 0 {
            holdStallAssertion()
        }
        guard wantsPlay, interruptionBeganAt == nil else {
            // Paused by the listener or held by a system
            // interruption: never nudge or re-resolve, and keep
            // the baseline fresh so resuming is not read as a
            // stall that already lasted the whole interruption.
            if !wantsPlay { endStallAssertion() }
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            return
        }
        guard !starting, !recovering, !mixing,
              let av, let item = av.currentItem, item.status != .failed else {
            // A resolve that takes over ten seconds must not be
            // read as a ten-second stall the moment it lands:
            // that fired an instant recovery over the just
            // started song and burned the attempt budget.
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            return
        }
        let raw = av.currentTime().seconds
        let now = raw.isFinite ? raw : position
        if isPlaying != wantsPlay { isPlaying = wantsPlay }
        checkStall(at: now, item: item)
    }
    /// Hold (and keep renewing) a background assertion for as
    /// long as playback intent is on. One assertion only buys
    /// about half a minute; the watchdog renews it well before
    /// expiry, so a silent stall, a seam resolve or a recovery
    /// in the background still has a live process to run in
    /// instead of being suspended and never coming back.
    private func holdStallAssertion() {
        if stallAssertion != .invalid,
           Date().timeIntervalSince(stallAssertionAt) < 20 { return }
        let old = stallAssertion
        var identifier: UIBackgroundTaskIdentifier = .invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: "soda-stall") { [weak self] in
            UIApplication.shared.endBackgroundTask(identifier)
            Task { @MainActor in
                guard let self, self.stallAssertion == identifier else { return }
                self.stallAssertion = .invalid
                if self.wantsPlay { self.holdStallAssertion() }
            }
        }
        stallAssertion = identifier
        stallAssertionAt = Date()
        if old != .invalid { UIApplication.shared.endBackgroundTask(old) }
    }
    private func endStallAssertion() {
        if stallAssertion != .invalid {
            UIApplication.shared.endBackgroundTask(stallAssertion)
            stallAssertion = .invalid
        }
    }

    /// Stall watchdog: intent to play + ready item + position not
    /// advancing. A short stall just gets a play nudge (the deep
    /// buffer usually refills); a long one re-resolves fresh.
    private func checkStall(at now: Double, item: AVPlayerItem) {
        // A long gap between ticks means the process was
        // suspended, not that the stream stalled: reset the
        // baseline instead of firing an instant re-resolve
        // (which could fail or land on a different stream).
        let tickGap = Date().timeIntervalSince(lastStallTickAt)
        lastStallTickAt = Date()
        if tickGap > 5 {
            // The process was suspended and just woke: if intent
            // is still to play, sound again right away instead
            // of sitting paused until the listener notices.
            lastAdvancePosition = now; lastAdvanceAt = Date()
            if wantsPlay, av?.rate == 0 {
                recoverAudio(); playAtRate(); holdStallAssertion()
            }
            return
        }
        guard wantsPlay, !recovering, !mixing, item.status != .failed else {
            lastAdvancePosition = now; lastAdvanceAt = Date()
            return
        }
        if abs(now - lastAdvancePosition) >= 0.25 {
            lastAdvancePosition = now; lastAdvanceAt = Date()
            if isLoading { isLoading = false }
            // Sounding again: background audio protects the
            // process now, the silent-gap assertion can go.
            endStallAssertion()
            return
        }
        let stalledFor = Date().timeIntervalSince(lastAdvanceAt)
        // build176: 歌单时长和流的实际时长常差几秒，只看
        // 歌单时长会把「实际已播完」当成中途卡顿去恢复同一首，
        // 表现为播完停了不切。取流自身时长为准。
        let itemDuration = item.duration.seconds
        let effectiveEnd = (itemDuration.isFinite && itemDuration > 0)
            ? itemDuration : duration
        let nearEnd = effectiveEnd > 0 && effectiveEnd - now < 2
        if nearEnd {
            // The end-of-item notification is the normal
            // advance, but it is a single point of failure:
            // if it is ever missed (consumed by a mix, fired
            // while a start was in flight, item swapped under
            // it), playback sat stopped at the tail forever
            // because this watchdog deliberately ignored the
            // last two seconds. A playhead parked at the end
            // for a few seconds with intent to play means the
            // song is over: advance here as the fallback.
            // next(auto:) still honours repeat-one and
            // sleep-after-current.
            if now >= effectiveEnd - 1.5, stalledFor >= 3,
               (av?.rate ?? 0) == 0 {
                lastAdvancePosition = now; lastAdvanceAt = Date()
                next(auto: true)
            }
            return
        }
        // build176: 时长对不上、结束通知又丢了时，尾巴最后
        // 几秒静默 6 秒以上也直接切下一首，不坐等恢复同一首。
        if duration > 0, duration - now < 6, stalledFor >= 6,
           (av?.rate ?? 0) == 0 {
            lastAdvancePosition = now; lastAdvanceAt = Date()
            next(auto: true)
            return
        }
        let thresholds = smartAudio
            ? SmartAudioEngine.stallThresholds(
                recoveryAttempts: recoveryAttempts)
            : (nudge: 3.0, recover: 10.0)
        if stalledFor >= thresholds.nudge {
            isLoading = true
            holdStallAssertion()
            if Date().timeIntervalSince(lastNudgeAt) >= thresholds.nudge {
                lastNudgeAt = Date()
                recoverAudio()
                playAtRate()
            }
        }
        if stalledFor >= thresholds.recover {
            lastAdvanceAt = Date()
            recoverPlayback(reason: nil)
        }
    }

    /// Re-resolve the current song fresh and resume where it
    /// dropped. Bounded attempts with the position preserved;
    /// a song that keeps dying finally reports instead of looping.
    private func recoverPlayback(reason: String?, cross: Bool = false) {
        guard let song = current, wantsPlay else {
            if !wantsPlay { isLoading = false }
            return
        }
        if recovering {
            pendingRecoveryCross = cross || (pendingRecoveryCross ?? false)
            return
        }
        guard recoveryAttempts < 3 else {
            // A song that keeps dying must not strand playback
            // paused, least of all in the background where nobody
            // sees it: move on. Only a one-song queue (or repeat
            // one) has nowhere to go and reports instead.
            if queue.count > 1, !repeatOne {
                recoveryAttempts = 0; recoveryResumePosition = -1
                next(auto: true)
            } else {
                endStallAssertion()
                isPlaying = false; wantsPlay = false; isLoading = false
                error = "播放中断：\(reason ?? "网络或解析服务异常")"
                updateNowPlaying()
            }
            return
        }
        recoveryAttempts += 1
        holdStallAssertion()
        recovering = true
        isLoading = true
        let live = av?.currentTime().seconds ?? 0
        let resume = live.isFinite && live > position ? live : position
        recoveryResumePosition = resume
        let attempt = recoveryAttempts
        // Re-resolving the same line after it handed over a
        // preview or truncated stream just returns the same
        // short address, and the song dies at the same spot
        // until attempts run out and the queue skips. The
        // second attempt (and any short-stream recovery) goes
        // through the same-song lines for a full stream.
        let useCross = cross || attempt >= 2
        Task { @MainActor [weak self] in
            guard let self else { return }
            let backgroundAssertion = self.beginBackgroundAssertion()
            defer { self.endBackgroundAssertion(backgroundAssertion) }
            // Small backoff so a flapping network is not hammered.
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
            guard self.current?.id == song.id, self.wantsPlay else {
                self.recovering = false
                return
            }
            let recoveryTier = self.smartAudio
                ? SmartAudioEngine.recoveryQuality(
                    picked: self.quality, attempt: attempt)
                : self.quality
            await self.start(song, resumeAt: resume, autoplay: true, countPlay: false, loadLyrics: false, fresh: true, crossOnly: useCross, qualityOverride: recoveryTier, fallbackStep: max(attempt - 1, 0))
            self.recovering = false
            self.lastAdvancePosition = resume; self.lastAdvanceAt = Date(); self.lastStallTickAt = Date()
            if let pendingCross = self.pendingRecoveryCross {
                self.pendingRecoveryCross = nil
                // Only revive the same song: if the recovery
                // already moved the queue on, the queued failure
                // belongs to a song that is no longer playing.
                let catalog = Double(song.durationMS) / 1000
                let endedEarly = catalog > 0 && catalog - self.position > 15
                    && self.duration > 0 && self.position >= self.duration - 2
                if self.current?.id == song.id, self.wantsPlay,
                   (self.av?.currentItem?.status == .failed || endedEarly) {
                    self.recoverPlayback(reason: nil, cross: pendingCross)
                }
            }
        }
    }

    private func upcomingSong() -> Song? {
        guard let current, queue.count > 1 else { return nil }
        if let plannedNextID, plannedNextID != current.id,
           let planned = queue.first(where: { $0.id == plannedNextID }) { return planned }
        let next: Song
        if shuffle {
            next = queue.filter { $0.id != current.id }.randomElement() ?? current
        } else {
            let idx = queue.firstIndex { $0.id == current.id } ?? 0
            next = queue[(idx + 1) % queue.count]
        }
        plannedNextID = next.id
        return next
    }
    /// Drop the planned / prepared next deck and its staged
    /// file. The deck currently playing is never touched.
    private func clearPreparedNext() {
        prepareTask?.cancel(); prepareTask = nil
        preparedNextID = nil; preparedNextItem = nil; preparedNextPlayer = nil
        preparedLoader?.invalidate(); preparedLoader = nil
        plannedNextID = nil
        if let preparedFileURL, preparedFileURL != activeStagedFileURL {
            try? FileManager.default.removeItem(at: preparedFileURL)
        }
        preparedFileURL = nil
    }
    private func stagedDirectory() -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("automix-stage", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// Remove staged files that are neither prepared nor playing.
    private func cleanupStagedFiles() {
        let keep = Set([preparedFileURL, activeStagedFileURL].compactMap { $0?.lastPathComponent })
        let dir = stagedDirectory()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        where !keep.contains(name) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }
    /// Download the resolved address to a local staged file.
    /// Returns nil on any failure; the seam then advances the
    /// plain way instead of mixing into a stream that stalls.
    private func stageFile(song: Song, from url: URL) async -> URL? {
        if url.isFileURL { return url }
        var request = URLRequest(url: url, timeoutInterval: 180)
        for (field, value) in StreamCache.headers(for: url) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (tmp, response) = try? await URLSession.shared.download(for: request) else {
            return nil
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        let bytes = (try? FileManager.default.attributesOfItem(
            atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0
        let minimum: Int64 = song.durationMS > 0
            ? max(300_000, Int64(song.durationMS / 1000) * 8_000)
            : 300_000
        guard bytes >= minimum else {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        var ext = url.pathExtension.lowercased()
        if !allowed.contains(ext) {
            switch (response.mimeType ?? "").lowercased() {
            case "audio/flac", "audio/x-flac": ext = "flac"
            case "audio/mp4", "audio/x-m4a": ext = "m4a"
            case "audio/aac": ext = "aac"
            case "audio/ogg": ext = "ogg"
            case "audio/wav", "audio/x-wav": ext = "wav"
            default: ext = "mp3"
            }
        }
        let safeID = song.id.components(
            separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let dest = stagedDirectory().appendingPathComponent(
            "\(song.platform.rawValue)-\(safeID.isEmpty ? "song" : safeID)-\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
    }
    /// Prepare the incoming deck early: resolve the next song
    /// and stage it to a local file while this one still has
    /// time left, so the handover never waits on the network.
    /// A paused stream deck does not pre-buffer (readyToPlay is
    /// metadata only), which is exactly where the seam paused.
    private func maybePrepareNext() {
        // build184: 备播 deck 会真的下载下一首前 15 秒。
        // 原来提前 120 秒就建 deck 跟当前歌抢带宽；地址
        // 预解析已由 prefetch 备好，deck 只在最后 50 秒
        // 建（AutoMix 需要无缝时仍提前）。音质不动。
        let lead = autoMix
            ? Double(max(NativeSourceConfig.current.preresolveLeadSeconds, 120))
            : 50
        guard wantsPlay, isPlaying, !repeatOne, !sleepAfterCurrent, duration > 20,
              duration - position <= lead,
              duration - position > 9,
              // Staging must not starve the song playing now:
              // start early only once it is safely buffered, or
              // inside the last stretch either way.
              bufferedAhead() >= 15
                || (duration - position <= 45
                    && UIApplication.shared.applicationState == .active),
              let nextSong = upcomingSong(), nextSong.id != current?.id,
              preparedNextID != nextSong.id, prepareTask == nil,
              // A next song that just failed to resolve is not
              // retried on every time-observer tick.
              !(prepareFailedID == nextSong.id
                && Date().timeIntervalSince(prepareFailedAt) < 30)
        else { return }
        preparedNextID = nextSong.id
        let quality = quality
        prepareTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.prepareTask = nil }
            guard let url = try? await resolver.resolve(song: nextSong, token: quality.rawValue) else {
                if preparedNextID == nextSong.id { preparedNextID = nil }
                prepareFailedID = nextSong.id
                prepareFailedAt = Date()
                return
            }
            guard !Task.isCancelled, preparedNextID == nextSong.id,
                  current?.id != nextSong.id else { return }
            var playURL = url
            var staged: URL?
            if !url.isFileURL, autoMix {
                // build176: 整首预下载只在 AutoMix 需要无缝
                // 交叉时做。平时它跟正在播的歌抢带宽（母带
                // 几十 MB），正是播放中卡的来源；不开 AutoMix
                // 时备好地址 + 流式 deck（可暂停预缓冲）就够切。
                staged = await stageFile(song: nextSong, from: url)
                guard !Task.isCancelled, preparedNextID == nextSong.id,
                      current?.id != nextSong.id else {
                    if let staged { try? FileManager.default.removeItem(at: staged) }
                    return
                }
                if let staged {
                    playURL = staged
                    StreamCache.adopt(file: staged, songID: nextSong.id, tier: quality.rawValue)
                }
            }
            let made = makeItem(url: playURL, song: nextSong, tier: quality)
            let item = made.item
            // build176: 备播 deck 暂停时也能预缓冲 15 秒，
            // 切过去不用从 0 缓冲。
            if staged == nil { item.preferredForwardBufferDuration = 10 } // build184: 备播少抢带宽，10 秒够无缝切
            await applyEQ(to: item)
            guard !Task.isCancelled, preparedNextID == nextSong.id,
                  current?.id != nextSong.id else {
                made.loader?.invalidate()
                if let staged { try? FileManager.default.removeItem(at: staged) }
                return
            }
            let deck = AVPlayer(playerItem: item)
            deck.automaticallyWaitsToMinimizeStalling = true // build176: 同 configure，缓冲空了要能自动续
            deck.volume = 0
            preparedNextItem = item
            preparedNextPlayer = deck
            preparedLoader = made.loader
            preparedFileURL = staged
            cleanupStagedFiles()
        }
    }
    /// Abort a mix without ever stranding playback: restore the
    /// outgoing volume, and if that song already ended (or is
    /// about to) while the mix owned the advance, start the
    /// next song through the normal path right away.
    private func abortMix(fromID: String, nextSong: Song) {
        mixing = false
        fadePlayer?.pause()
        fadePlayer = nil
        fadeLoader?.invalidate(); fadeLoader = nil
        let ended = mixOldEnded || duration - position <= 1
        mixOldEnded = false
        applyVolume()
        guard ended, wantsPlay, current?.id == fromID else { return }
        Task { await start(nextSong) }
    }
    private func maybeBeginMix() {
        guard autoMix, isPlaying, wantsPlay, !repeatOne, !sleepAfterCurrent, !mixing, duration > 20,
              let fromID = current?.id, mixAttemptedFromID != fromID else { return }
        let remaining = duration - position
        guard remaining > 0.5, remaining <= 8, let nextSong = upcomingSong(), let old = av else { return }
        // Only a prepared, playable incoming deck may mix.
        // If it is not ready, do not enter mixing at all:
        // the plain end-of-song advance hands over (and
        // start() reuses the prepared deck if it lands by
        // then), so playback never sits paused waiting.
        guard preparedNextID == nextSong.id, let item = preparedNextItem,
              let incoming = preparedNextPlayer, item.status == .readyToPlay,
              preparedFileURL != nil || item.isPlaybackLikelyToKeepUp else { return }
        mixing = true
        mixOldEnded = false
        mixAttemptedFromID = fromID
        mixGeneration += 1
        let generation = mixGeneration
        let fade = remaining
        preparedNextID = nil; preparedNextItem = nil; preparedNextPlayer = nil
        plannedNextID = nil
        fadePlayer = incoming
        fadeLoader = preparedLoader; preparedLoader = nil
        let stagedFile = preparedFileURL
        preparedFileURL = nil
        mixTask = Task { @MainActor [weak self] in
            guard let self else { return }
            incoming.volume = 0
            incoming.rate = Float(playbackRate)
            let steps = 40
            for step in 1...steps {
                if Task.isCancelled || generation != mixGeneration { return }
                if mixOldEnded { break }
                let t = Float(step) / Float(steps)
                old.volume = effectiveVolume * sqrt(1 - t)
                incoming.volume = effectiveVolume * sqrt(t)
                try? await Task.sleep(nanoseconds: UInt64(fade / Double(steps) * 1_000_000_000))
            }
            guard !Task.isCancelled, generation == mixGeneration, mixing else { return }
            old.pause()
            av = incoming
            attachSession(to: incoming)
            fadePlayer = nil
            currentLoader?.invalidate()
            currentLoader = fadeLoader; fadeLoader = nil
            activeStagedFileURL = stagedFile
            cleanupStagedFiles()
            mixing = false
            mixOldEnded = false
            current = nextSong
            wantsPlay = true
            isPlaying = true
            isLoading = item.status != .readyToPlay
            recoveryAttempts = 0; recoveryResumePosition = -1
            shortStreamSeen = nil; shortStreamRecoverySongID = nil
            prefetchedID = nil
            let now = incoming.currentTime().seconds
            position = now.isFinite ? now : 0
            positionStamp = Date(); lastPositionPublish = position
            lastAdvancePosition = position; lastAdvanceAt = Date()
            lyrics = SodaLyrics(); lyricsLoading = true; activeLyricIndex = nil; publishedLyric = nil
            duration = Double(nextSong.durationMS) / 1000
            applyVolume()
            playAtRate()
            onPlay?(nextSong)
            savePlaybackState()
            watch(item)
            updateNowPlaying()
            let loaded = await SearchService.lyrics(for: nextSong)
            if current?.id == nextSong.id {
                lyrics = loaded; lyricsLoading = false; publishedLyric = nil
                refreshActiveLyric(at: position)
                updateNowPlaying(); publishLyricIfChanged()
            }
        }
    }
    private var prefetchedID: String?
    private var prefetchedAt: [String: Date] = [:]
    private var prefetchTask: Task<Void, Never>?
    /// build190: 本轮预解析的目标歌单，start() 靠它判断
    /// 切到的歌是不是正在备的那首（是就不取消预解析）。
    private var prefetchTargetIDs: Set<String> = []
    private var prefetchGeneration = 0
    /// Racing + cache: resolve the next song early (address lands
    /// in the persistent cache) and warm its first bytes, so the
    /// switch is instant.
    /// Seconds already buffered ahead of the playhead.
    private func bufferedAhead() -> Double {
        guard let item = av?.currentItem else { return 0 }
        let now = item.currentTime().seconds
        guard now.isFinite else { return 0 }
        var ahead = 0.0
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds, end = start + range.duration.seconds
            if start.isFinite, end.isFinite, now >= start - 1, end > now {
                ahead = max(ahead, end - now)
            }
        }
        return ahead
    }
    private func maybePrefetchNext() {
        // build172: 随意切歌流畅——不只备下一首。当前歌缓冲
        // 够 3 秒后，后台按离当前歌的远近把整列（前后各
        // 一圈，最多 30 首；随机播放则备已定的下一首 +
        // 队列里其余歌）的播放地址提前解析好进缓存，
        // 点哪首直接命中地址起播，不再现等插件/线路解析
        // （实测现解析最少 7 秒）。不降音质：预解析用的
        // 就是当前选的音质档。两条道并行、道内顺序解析，
        // 不一窝蜂打插件；只有最近的一首顺带预热首字节，
        // 其余只备地址，免得抢正在播的歌的带宽。
        // 地址缓存约 8~20 分钟过期，备过 10 分钟的歌
        // 重新排队刷新，长听时整列一直是热的。
        // LiveContainer guest processes get a much smaller
        // memory budget than a sideloaded app, and the seam
        // (prepared deck handover + next resolve + artwork)
        // is the heaviest moment: never start the 30-song
        // pre-resolve in the last stretch of a song.
        // build190: 门槛放宽——旧门槛（播满 8 秒+缓冲 20
        // 秒）下快速切歌时下一首永远没备好，每次现解析。
        // 出声 2 秒、缓冲 8 秒就开始备；预解析跟当前歌
        // 抢网络时 lane 内还有 bufferedAhead<12 让路检查。
        guard isPlaying, duration > 0, position >= 2, bufferedAhead() >= 8,
              duration - position > 20,
              prefetchTask == nil, prepareTask == nil,
              let current, queue.count > 1,
              let idx = queue.firstIndex(where: { $0.id == current.id })
        else { return }
        let now = Date()
        var ordered: [Song] = []
        var seen: Set<String> = [current.id]
        func add(_ song: Song) {
            guard !seen.contains(song.id), song.localFile == nil else { return }
            seen.insert(song.id)
            ordered.append(song)
        }
        if shuffle {
            if let planned = upcomingSong() { add(planned) }
            for song in queue { add(song) }
        } else {
            let n = queue.count
            for distance in 1...min(n - 1, 30) {
                add(queue[(idx + distance) % n])
                add(queue[(idx - distance % n + n) % n])
            }
        }
        // build184: 只备最近 3 首（下一首/上一首/下下首）。
        // build176 的 6 首逐首打插件解析，聚合漫游跨平台
        // 时仍跟正在播的母带流抢网络和 JS 运行时。
        let targets = Array(ordered.filter { song in
            guard let at = prefetchedAt[song.id] else { return true }
            return now.timeIntervalSince(at) > 600
        }.prefix(3))
        guard !targets.isEmpty else { return }
        if prefetchedAt.count > 200 {
            prefetchedAt = prefetchedAt.filter {
                now.timeIntervalSince($0.value) <= 600
            }
        }
        prefetchedID = targets.first?.id
        prefetchTargetIDs = Set(targets.map(\.id))
        prefetchGeneration += 1
        let generation = prefetchGeneration
        let quality = quality
        let lanes = [targets] // build176: 单道顺序解析，不并行打插件
        prefetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // 被切歌取消的旧任务收尾时不能清掉新一轮
                // 预解析的引用。
                if self.prefetchGeneration == generation {
                    self.prefetchTask = nil
                    self.prefetchTargetIDs = []
                }
            }
            await withTaskGroup(of: Void.self) { group in
                for (laneIndex, lane) in lanes.enumerated() where !lane.isEmpty {
                    group.addTask { @MainActor [weak self] in
                        for (position, target) in lane.enumerated() {
                            guard let self, !Task.isCancelled else { return }
                            if self.starting
                                || self.bufferedAhead() < 6 // build190: 跟放宽后的启动门槛对齐，缓冲真薄了才让路
                                || (self.duration > 0
                                    && self.duration - self.position < 15) {
                                // 当前歌缓冲变薄就让路，
                                // 这首不记已备，之后再排。
                                continue
                            }
                            // 队列已换掉的歌不用再备，省插件请求。
                            guard self.queue.contains(where: { $0.id == target.id })
                            else { continue }
                            let resolved = try? await self.resolver.resolve(
                                song: target, token: quality.rawValue)
                            // 试过才记时间：被切歌取消的
                            // 不会假装已备好 10 分钟。
                            if !Task.isCancelled {
                                self.prefetchedAt[target.id] = Date()
                            }
                            guard let url = resolved,
                                  !url.isFileURL else { continue }
                            // 只有最近的一首预热首字节。
                            guard laneIndex == 0, position == 0 else { continue }
                            // build184: 原来逐字节 async 迭代
                            // 262144 次且跑在主线程任务里，
                            // 预热本身就把播放页拖卡。整段
                            // 下载丢弃即可，CDN 边缘已热。
                            var req = URLRequest(url: url, timeoutInterval: 10)
                            req.setValue("bytes=0-262143",
                                         forHTTPHeaderField: "Range")
                            _ = try? await URLSession.shared.data(for: req)
                        }
                    }
                }
            }
        }
    }
    private func cancelMix(advanceIfEnded: Bool = true) {
        mixGeneration += 1
        let oldEnded = mixOldEnded
        mixOldEnded = false
        guard mixing else { return }
        mixTask?.cancel()
        mixTask = nil
        fadePlayer?.pause()
        fadePlayer = nil
        fadeLoader?.invalidate(); fadeLoader = nil
        mixing = false
        applyVolume()
        // The outgoing song already finished under the fade and
        // its end signal was consumed by the mix: advance now or
        // playback sits silent with no event left to move it.
        // Callers that own the next action themselves (start,
        // pause, seek, interruption) pass false: advancing there
        // raced their own start and skipped a song mid-play.
        if advanceIfEnded, oldEnded, wantsPlay { next(auto: true) }
    }
    func toggle() {
        seekTask?.cancel(); seekTask = nil
        guard let av else {
            if let current {
                let resume = position
                Task { await start(current, resumeAt: resume, autoplay: true, countPlay: false, loadLyrics: lyrics.lines.isEmpty) }
            }
            return
        }
        if wantsPlay {
            cancelMix(advanceIfEnded: false); av.pause(); isPlaying = false; wantsPlay = false; isLoading = false
            endStallAssertion()
            let now = av.currentTime().seconds
            if now.isFinite { position = now }
        } else {
            recoverAudio(); isPlaying = true; wantsPlay = true
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            playAtRate(); holdStallAssertion()
        }
        positionStamp = Date(); lastPositionPublish = position
        refreshActiveLyric(at: position)
        savePlaybackPosition(force: true)
        updateNowPlaying()
    }
    func seek(_ rawSeconds: Double) {
        cancelMix(advanceIfEnded: false)
        mixAttemptedFromID = nil
        let ceiling = duration > 1 ? duration - 0.5 : rawSeconds
        let seconds = min(max(rawSeconds, 0), max(ceiling, 0))
        av?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        if wantsPlay { playAtRate(); holdStallAssertion() }
        lastAdvancePosition = seconds; lastAdvanceAt = Date()
        position = seconds; positionStamp = Date(); lastPositionPublish = seconds
        refreshActiveLyric(at: seconds)
        savePlaybackPosition(force: true)
        publishProgress()
        publishLyricIfChanged()
    }
    func next(auto: Bool = false) {
        guard let current, !queue.isEmpty else { return }
        // Recorded once here, the single advance point: a song
        // that played to its end completed, a manual next is a
        // skip. Playback itself is untouched.
        SodaEventStore.shared.record(auto ? .trackCompleted : .trackSkipped,
                                     song: current, source: "player")
        if auto && sleepAfterCurrent {
            sleepAfterCurrent = false
            cancelMix(advanceIfEnded: false); av?.pause(); isPlaying = false; wantsPlay = false; isLoading = false
            updateNowPlaying(); savePlaybackPosition(force: true)
            return
        }
        if auto && repeatOne { Task { await start(current, autoplay: true) }; return }
        // Advance to the planned song: in shuffle the prepared
        // deck was armed for that pick, and re-rolling here
        // threw it away and resolved fresh at the seam.
        let idx = queue.firstIndex { $0.id == current.id } ?? 0
        let nextSong = upcomingSong() ?? queue[(idx + 1) % queue.count]
        if auto {
            artworkCache = artworkCache.filter { $0.key == nextSong.id }
            animatedCache = animatedCache.filter { $0.key == nextSong.id }
            motionCache = motionCache.filter { $0.key == nextSong.id }
        }
        Task { await start(nextSong, autoplay: auto || wantsPlay) }
    }
    func previous() {
        guard let current, !queue.isEmpty else { return }
        if position > 3 { seek(0); return }
        let idx = queue.firstIndex { $0.id == current.id } ?? 0
        let prevSong = queue[(idx - 1 + queue.count) % queue.count]
        Task { await start(prevSong, autoplay: wantsPlay) }
    }
    private func recoverAudio() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        if isPlaying { playAtRate() }
    }
    private func updateNowPlaying() {
        guard let current else { return }
        reclaimSessionIfNeeded(whilePlaying: isPlaying)
        commandCenter.likeCommand.isActive = Library.shared.isLiked(current)
        let formatted = nowPlayingTitleArtist()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: formatted.title,
            MPMediaItemPropertyArtist: formatted.artist,
            MPMediaItemPropertyAlbumTitle: current.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, duration > 0 ? min(position, duration) : position),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: playbackRate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        publishedLyric = currentLyricLine()
        let total = duration > 0 ? duration : Double(current.durationMS) / 1000
        if total > 0 { info[MPMediaItemPropertyPlaybackDuration] = total }
        publishedDuration = total; publishedPlaying = isPlaying
        // Lock screen cover: artwork must ride in
        // the same info write, never dropped then re-added async.
        let peeked = CoverCache.shared.peek(current.cover, large: true)
            ?? CoverCache.shared.peek(current.cover)
        if let img = peeked,
           artworkCache[current.id] == nil
            || (artworkCoverSide[current.id] ?? 0) < max(img.size.width, img.size.height) * 0.9 {
            let art = Self.makeArtwork(img)
            if artworkCache.count > 8 { artworkCache.removeAll(); artworkCoverSide.removeAll() }
            artworkCache[current.id] = art
            artworkCoverSide[current.id] = max(img.size.width, img.size.height)
            info[MPMediaItemPropertyArtwork] = art
        } else if let art = artworkCache[current.id] {
            info[MPMediaItemPropertyArtwork] = art
        }
        // Dynamic cover rides in this same first write, never
        // dropped and re-added: cached entries, or built now from
        // the already-cached cover image.
        if dynamicCover {
            if let cached = animatedCache[current.id] {
                for (key, value) in cached { info[key] = value }
            } else if let img = CoverCache.shared.peek(current.cover, large: true) ?? CoverCache.shared.peek(current.cover) {
                for (key, value) in animatedEntries(for: current, cover: img) {
                    info[key] = value
                }
            }
            if let motion = motionCache[current.id] {
                for (key, value) in motion { info[key] = value }
            }
        }
        infoCenter.playbackState = isPlaying ? .playing : .paused
        infoCenter.nowPlayingInfo = info
        // Cover + lock-screen dynamic cover, filled in async so
        // playback never waits on artwork.
        let song = current
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Locked, a track change must not download and decode
            // a full-size cover or build animated entries: that
            // heavy work in the background is what gets the
            // process killed. Cached art still rides along; the
            // rest fills in on the next foreground write.
            let image: UIImage?
            if UIApplication.shared.applicationState == .active {
                // build184: 高清封面多尺寸试探延后 1.5 秒，
                // 先让音频流把缓冲垫起来。已有缓存图时
                // peek 已同步上屏，不受影响。
                if CoverCache.shared.peek(song.cover, large: true) == nil {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard self.current?.id == song.id else { return }
                }
                image = await CoverCache.shared.image(for: song.cover, large: true)
            } else {
                image = CoverCache.shared.peek(song.cover, large: true)
                    ?? CoverCache.shared.peek(song.cover)
            }
            guard let image, self.current?.id == song.id else { return }
            var merged = infoCenter.nowPlayingInfo ?? info
            let side = max(image.size.width, image.size.height)
            if self.artworkCache[song.id] == nil
                || (self.artworkCoverSide[song.id] ?? 0) < side * 0.9 {
                let art = Self.makeArtwork(image)
                if self.artworkCache.count > 8 { self.artworkCache.removeAll(); self.artworkCoverSide.removeAll() }
                self.artworkCache[song.id] = art
                self.artworkCoverSide[song.id] = side
                merged[MPMediaItemPropertyArtwork] = art
            }
            if self.dynamicCover,
               UIApplication.shared.applicationState == .active
                || self.animatedCache[song.id] != nil {
                for (key, value) in self.animatedEntries(for: song, cover: image) {
                    merged[key] = value
                }
                if let motion = self.motionCache[song.id] {
                    for (key, value) in motion { merged[key] = value }
                }
                self.startMotionLookup(for: song, cover: image)
            }
            // Refresh the lyric title at merge time so a line that
            // changed while the cover loaded is not written back.
            let formatted = self.nowPlayingTitleArtist()
            merged[MPMediaItemPropertyTitle] = formatted.title
            merged[MPMediaItemPropertyArtist] = formatted.artist
            merged[MPMediaItemPropertyAlbumTitle] = song.album
            self.publishedLyric = self.currentLyricLine()
            merged[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, self.duration > 0 ? min(self.position, self.duration) : self.position)
            merged[MPNowPlayingInfoPropertyPlaybackRate] = self.isPlaying ? playbackRate : 0.0
            merged[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playbackRate
            if self.duration > 0 { merged[MPMediaItemPropertyPlaybackDuration] = self.duration }
            guard self.current?.id == song.id else { return }
            infoCenter.nowPlayingInfo = merged
        }
    }
    private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        // 1080 at scale 1 (the default renderer multiplies by the
        // screen scale, so a cap here is the true pixel side):
        // the lock screen expands artwork across a ~1179px-wide
        // display, and the old 512 cap was upscaled >2x and read
        // as blurry (user screenshot 2026-12-24). The artwork
        // cache is capped at 8 songs to bound the bitmap memory.
        let side = max(min(max(image.size.width, image.size.height), 1080), 1)
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let square = renderer.image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in square }
    }
    private var publishedDuration: Double = 0
    private var publishedPlaying: Bool?
    /// Lock-screen progress: merge elapsed + duration +
    /// rate into the existing info (artwork untouched). The system
    /// extrapolates elapsed from the rate between writes, so this
    /// only runs when duration lands, play state flips, or on seek.
    private func publishProgress() {
        guard current != nil else { return }
        if isPlaying { reclaimSessionIfNeeded(whilePlaying: true) }
        guard var info = infoCenter.nowPlayingInfo, !info.isEmpty else {
            updateNowPlaying(); return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, duration > 0 ? min(position, duration) : position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playbackRate
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        infoCenter.playbackState = isPlaying ? .playing : .paused
        infoCenter.nowPlayingInfo = info
        publishedDuration = duration; publishedPlaying = isPlaying
    }
    /// Set the rate, never playImmediately: bypassing the
    /// wait-to-minimize-stalling gate meant an emptied buffer
    /// stalled with no automatic resume (the song just sat
    /// paused), and a silent player loses background-audio
    /// protection. Setting rate puts the player in the waiting
    /// state instead: the system keeps the session alive and
    /// resumes on its own the moment data flows again.
    private func playAtRate() { av?.rate = Float(playbackRate) }

    /// Headset / lock screen / Control Center remote commands.
    /// Wired and Bluetooth headsets map one press to
    /// togglePlayPause, two presses to next, three to previous,
    /// and press-and-hold to seek; every command the system
    /// offers is wired so no press lands nowhere.
    private func setupRemote() {
        let c = commandCenter
        c.playCommand.isEnabled = true
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }; return .success }
        c.pauseCommand.isEnabled = true
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }; return .success }
        c.togglePlayPauseCommand.isEnabled = true
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.stopCommand.isEnabled = true
        c.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.toggle(); self.seek(0)
            }
            return .success
        }
        c.nextTrackCommand.isEnabled = true
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.isEnabled = true
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        // No skipForward/skipBackward (±15s): enabling them makes
        // iOS show "back 15s / forward 15s" on the lock screen and
        // Control Center instead of previous/next track, so the
        // track buttons vanish. Keep them off so 上一首/下一首 stay.
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
        c.seekForwardCommand.isEnabled = true
        c.seekForwardCommand.addTarget { [weak self] event in
            guard let e = event as? MPSeekCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.holdSeek(forward: true, begin: e.type == .beginSeeking) }
            return .success
        }
        c.seekBackwardCommand.isEnabled = true
        c.seekBackwardCommand.addTarget { [weak self] event in
            guard let e = event as? MPSeekCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.holdSeek(forward: false, begin: e.type == .beginSeeking) }
            return .success
        }
        c.changePlaybackPositionCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(e.positionTime) }
            return .success
        }
        c.changePlaybackRateCommand.isEnabled = true
        c.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 0.75, 1, 1.25, 1.5, 2]
        c.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            Task { @MainActor in
                guard let self else { return }
                self.playbackRate = Double(e.playbackRate)
                if self.isPlaying { self.playAtRate() }
                self.publishProgress()
            }
            return .success
        }
        c.changeShuffleModeCommand.isEnabled = true
        c.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.shuffle = e.shuffleType != .off }
            return .success
        }
        c.changeRepeatModeCommand.isEnabled = true
        c.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.repeatOne = e.repeatType == .one }
            return .success
        }
        c.likeCommand.isEnabled = true
        c.likeCommand.localizedTitle = "我喜欢"
        c.likeCommand.addTarget { [weak self] event in
            Task { @MainActor in
                guard let self, let current = self.current else { return }
                let liked = Library.shared.isLiked(current)
                if (event as? MPFeedbackCommandEvent)?.isNegative == true {
                    if liked { Library.shared.toggleLike(current) }
                } else if !liked {
                    Library.shared.toggleLike(current)
                }
                self.commandCenter.likeCommand.isActive = Library.shared.isLiked(current)
            }
            return .success
        }
    }

    /// Press-and-hold seek from a headset: step every 0.4s
    /// until the system reports the press ended.
    private func holdSeek(forward: Bool, begin: Bool) {
        seekTask?.cancel(); seekTask = nil
        guard begin else { return }
        seekTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let target = forward
                    ? min(self.position + 10, self.duration > 0 ? self.duration : self.position + 10)
                    : max(self.position - 10, 0)
                self.seek(target)
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }


    /// Live download fraction per song id, 0...1, for progress UI.
    @Published var downloadProgress: [String: Double] = [:]
    /// Songs currently downloading, for the downloads page list.
    @Published var downloadSongs: [String: Song] = [:]

    private var downloadTasks: [String: Task<Song, Error>] = [:]
    func download(_ song: Song) async throws -> Song {
        if let running = downloadTasks[song.id] { return try await running.value }
        let task = Task { @MainActor in try await self.performDownload(song) }
        downloadTasks[song.id] = task
        defer { downloadTasks[song.id] = nil }
        return try await task.value
    }
    private func performDownload(_ song: Song) async throws -> Song {
        downloadProgress[song.id] = 0
        downloadSongs[song.id] = song
        defer { downloadProgress[song.id] = nil; downloadSongs[song.id] = nil }
        if song.hasLocalFile { return song }
        // Same routes as playback, in order: the chosen download
        // tier fresh (never a cached playback address that may
        // have expired), then each lower tier, then the strict
        // same-song search. A tier that cannot be had steps down
        // instead of failing the whole download.
        let tiers: [Quality] = [.master, .hires, .lossless, .high, .standard]
        let startTier = tiers.firstIndex(of: downloadQuality) ?? 0
        var reasons: [String] = []
        for tier in tiers[startTier...] {
            do {
                let url = try await resolver.resolve(
                    song: song, token: tier.rawValue, fresh: true)
                return try await fetchDownload(song, from: url)
            } catch {
                reasons.append("\(tier.name)：\(error.localizedDescription)")
            }
        }
        do {
            let url = try await resolver.resolveCross(
                song: song, token: Quality.high.rawValue)
            return try await fetchDownload(song, from: url)
        } catch {
            reasons.append("同歌兜底：\(error.localizedDescription)")
        }
        throw SodaError.message(
            "下载失败，已试\(reasons.count)条线路。\(reasons.last ?? "")")
    }

    private func fetchDownload(_ song: Song, from url: URL) async throws -> Song {
        if url.isFileURL { return song }
        var request = URLRequest(url: url.httpsUpgraded, timeoutInterval: 120)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        let host = url.host ?? ""
        if host.contains("126.net") || host.contains("music.163") {
            request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        } else if host.contains("gtimg.cn") || host.contains("qq.com") {
            request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        } else if host.contains("kugou") {
            request.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        } else if host.contains("kuwo") {
            request.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
        } else if host.contains("bilivideo") || host.contains("akamaized") {
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        }
        let (tmp, response): (URL, URLResponse) =
            try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: request) { tmp, response, error in
                if let error { continuation.resume(throwing: error) }
                else if let tmp, let response {
                    let keep = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString)
                    do {
                        try FileManager.default.moveItem(at: tmp, to: keep)
                        continuation.resume(returning: (keep, response))
                    } catch { continuation.resume(throwing: error) }
                } else {
                    continuation.resume(throwing: SodaError.message("下载失败"))
                }
            }
            let observation = task.progress.observe(\.fractionCompleted) { progress, _ in
                // -1 means the server gave no length; the UI shows
                // an indeterminate spinner instead of a fake percent.
                let value = progress.totalUnitCount > 0
                    ? min(max(progress.fractionCompleted, 0), 1) : -1
                Task { @MainActor [weak self] in
                    guard let self,
                          let shown = self.downloadProgress[song.id]
                    else { return }
                    // Progress KVO fires per received chunk and
                    // every write re-renders observers of Player;
                    // only publish visible movement.
                    if value < 0 || shown < 0
                        || abs(value - shown) >= 0.01 || value >= 1 {
                        self.downloadProgress[song.id] = value
                    }
                }
            }
            task.resume()
            Task {
                while task.state == .running || task.state == .suspended {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                _ = observation
            }
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: tmp)
            throw SodaError.message("下载地址返回 \(http.statusCode)")
        }
        let bytes = (try? FileManager.default.attributesOfItem(
            atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0
        // An error page or a preview fragment is not a download:
        // a full song at even 128k runs about 16KB per second.
        let minimum: Int64 = song.durationMS > 0
            ? max(300_000, Int64(song.durationMS / 1000) * 8_000)
            : 300_000
        guard bytes >= minimum else {
            try? FileManager.default.removeItem(at: tmp)
            throw SodaError.message(
                "只拿到 \(bytes / 1024)KB，像是试听片段或错误页")
        }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        let ext = allowed.contains(url.pathExtension.lowercased())
            ? url.pathExtension.lowercased() : "mp3"
        let safeHandle = song.handle.components(
            separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let dest = dir.appendingPathComponent(
            "\(song.platform.rawValue)-\(safeHandle.isEmpty ? UUID().uuidString : safeHandle).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        var saved = song; saved.localFile = dest.lastPathComponent
        return saved
    }
}
