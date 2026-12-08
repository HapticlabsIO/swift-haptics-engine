#if canImport(AVFoundation) && canImport(CoreHaptics)
import AVFoundation
import CoreHaptics

/// How far ahead a playback that plays media audio through Core Haptics starts its players, so
/// that its engine starts the haptics and the audio together, on time. Core Haptics plays nothing
/// of audio it starts late: on an iPhone 8, a freshly started engine missed all of 3 MB of audio
/// with 0.05 s
private let coreHapticsStartLead: TimeInterval = 0.1

/// Haptic patterns, prepared for Core Haptics.
struct PreparedPatterns {
    let patterns: [HapticPattern]
    /// `patterns` for Core Haptics, or none if it rejects one
    let coreHapticsPatterns: [CHHapticPattern]

    init(_ patterns: [HapticPattern]) {
        self.patterns = patterns
        do {
            coreHapticsPatterns = try patterns.map { try $0.coreHapticsPattern() }
        } catch {
            logger.error("Failed to create the haptic patterns: \(String(describing: error), privacy: .public)")
            coreHapticsPatterns = []
        }
    }

    /// - Returns: `coreHapticsPatterns`, the first of which plays `audio` along, or a pattern of
    ///   `audio` alone if there are none, so that no other player plays it
    /// - Throws: If Core Haptics rejects the pattern with the audio
    func coreHapticsPatterns(playingAlong audio: [CoreHapticsAudioEvent]) throws -> [CHHapticPattern] {
        let first = coreHapticsPatterns.isEmpty ? HapticPattern(events: []) : patterns[0]
        return try [first.coreHapticsPattern(playingAlong: audio)] + coreHapticsPatterns.dropFirst()
    }
}

/// A loaded haptic file with what plays it.
@MainActor
final class PlayableHaptics {
    let loaded: LoadedHaptics
    /// The haptics as `loaded.hapticsOptions` play them
    let hapticPatterns: PreparedPatterns
    /// Players prepared to play each of `loaded.audio`, by its index, which playbacks take and
    /// give back. One per audio to begin with, so that the first playback starts right away
    private var idleAudioPlayers: [Int: [AVAudioPlayer]] = [:]

    /// Prepares `loaded` to play, leaving out what can't be prepared.
    init(_ loaded: LoadedHaptics) {
        self.loaded = loaded
        hapticPatterns = PreparedPatterns(loaded.patterns)
        for index in loaded.audio.indices {
            if let player = makeAudioPlayer(for: index) {
                idleAudioPlayers[index] = [player]
            }
        }
    }

    /// - Returns: A player prepared to play `loaded.audio[index]`, which no other playback plays
    ///   on, or nil if its audio can't be played
    func takeAudioPlayer(for index: Int) -> AVAudioPlayer? {
        idleAudioPlayers[index]?.popLast() ?? makeAudioPlayer(for: index)
    }

    /// Takes back a player from `takeAudioPlayer(for:)` once its playback is done with it.
    func giveBack(_ player: AVAudioPlayer, for index: Int) {
        player.stop()
        player.currentTime = 0
        player.prepareToPlay()
        idleAudioPlayers[index, default: []].append(player)
    }

    private func makeAudioPlayer(for index: Int) -> AVAudioPlayer? {
        let audio = loaded.audio[index]
        do {
            let player = try AVAudioPlayer(contentsOf: audio.file)
            // Before preparing, so that playbacks can stretch the audio
            player.enableRate = true
            player.prepareToPlay()
            return player
        } catch {
            logger.error("Failed to prepare the audio \(audio.file.path, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

/// A playback of a haptic file, which completes once: when it ends or is aborted.
@MainActor
final class Playback {
    private let onStart: @MainActor (PlaybackStart) -> Void
    private var completion: (@MainActor () -> Void)?
    /// The Core Haptics players of the haptics, and of the media audio Core Haptics plays. Held
    /// until the playback completes, as their audio counts towards what Core Haptics holds
    private var hapticPlayers: [CHHapticPatternPlayer] = []
    private var playable: PlayableHaptics?
    /// The audio players taken from `playable`, with the volume each plays at unless muted
    private var audio: [(player: AVAudioPlayer, index: Int, volume: Float)] = []
    private var timers: [OnTimeTimer] = []

    /// Whether the media's audio that `AVAudioPlayer`s play is silent. The engine that plays media
    /// audio mutes the rest
    var isAudioMuted: Bool {
        didSet {
            for (player, _, volume) in audio {
                player.volume = isAudioMuted ? 0 : volume
            }
        }
    }

    init(onStart: @escaping @MainActor (PlaybackStart) -> Void, completion: @escaping @MainActor () -> Void, isAudioMuted: Bool) {
        self.onStart = onStart
        self.completion = completion
        self.isAudioMuted = isAudioMuted
    }

    /// Plays `playable` with `options`, unless the playback is aborted, and completes after its
    /// duration.
    ///
    /// Core Haptics plays the media audio that it can (see `LoadedAudio.coreHapticsEvent(playing:)`)
    /// in the player of the first haptic pattern, on `mediaAudioEngine`, so that the audio and the
    /// haptics play on one clock. `AVAudioPlayer`s play the rest of the audio, and all of it if
    /// Core Haptics can't hold it. Without audio for Core Haptics, the haptics play on
    /// `hapticEngine`.
    ///
    /// - Parameters:
    ///   - hapticPatterns: The haptics of `playable` as `options` play them
    ///   - mediaAudioEngine: Returns the engine that plays media audio, which it makes the first
    ///     time, or nil if there's none
    func start(
        _ playable: PlayableHaptics,
        hapticPatterns: PreparedPatterns,
        options: PlaybackOptions,
        on hapticEngine: CHHapticEngine?,
        mediaAudioEngine: () -> CHHapticEngine?
    ) {
        guard completion != nil else {
            return
        }
        self.playable = playable
        let seek = options.haptics.seek
        let playedAudio = playable.loaded.audio.indices.filter { playable.loaded.audio[$0].end(playing: options.haptics) > seek }
        let coreHapticsAudio = playedAudio.compactMap { index in
            playable.loaded.audio[index].coreHapticsEvent(playing: options).map { (index: index, event: $0) }
        }

        // When the players start, on the host clock, which is the engines', or nil for right away
        var coreHapticsStart: TimeInterval?
        var coreHapticsAudioIndices = Set<Int>()
        if !coreHapticsAudio.isEmpty, let mediaAudioEngine = mediaAudioEngine(), started(mediaAudioEngine) {
            do {
                hapticPlayers = try makePlayers(
                    of: hapticPatterns.coreHapticsPatterns(playingAlong: coreHapticsAudio.map(\.event)),
                    on: mediaAudioEngine
                )
                coreHapticsAudioIndices = Set(coreHapticsAudio.map(\.index))
                // After making the players, which load the audio
                coreHapticsStart = mediaAudioEngine.currentTime + coreHapticsStartLead
            } catch {
                logger.info("Core Haptics can't play the media audio, so another player plays it: \(String(describing: error), privacy: .public)")
            }
        }
        if coreHapticsStart == nil, let hapticEngine, !hapticPatterns.coreHapticsPatterns.isEmpty, started(hapticEngine) {
            do {
                hapticPlayers = try makePlayers(of: hapticPatterns.coreHapticsPatterns, on: hapticEngine)
            } catch {
                logger.error("Failed to play the haptics: \(String(describing: error), privacy: .public)")
            }
        }
        do {
            for player in hapticPlayers {
                try player.start(atTime: coreHapticsStart ?? CHHapticTimeImmediate)
            }
        } catch {
            logger.error("Failed to play the haptics: \(String(describing: error), privacy: .public)")
            stopHapticPlayers()
            coreHapticsAudioIndices = []
        }
        let hostTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let start = coreHapticsStart ?? hostTime
        // 0 if starting the players took longer than the lead
        let startDelay = max(start - hostTime, 0)

        let audioDurationScale = options.haptics.audioDurationScale
        for index in playedAudio where !coreHapticsAudioIndices.contains(index) {
            let loadedAudio = playable.loaded.audio[index]
            guard let player = playable.takeAudioPlayer(for: index) else {
                continue
            }
            let clipStart = loadedAudio.start(playing: options.haptics)
            let clipEnd = loadedAudio.end(playing: options.haptics)
            let volume = loadedAudio.volume(playing: options.audioVolume)
            player.rate = Float(1 / audioDurationScale)
            player.volume = isAudioMuted ? 0 : volume
            audio.append((player, index, volume))
            player.currentTime = max(seek - clipStart, 0) / audioDurationScale
            player.play(atTime: player.deviceCurrentTime + startDelay + max(clipStart - seek, 0))
            // Where the clip is cut off before its audio ends
            if clipEnd < clipStart + loadedAudio.fileDuration * audioDurationScale {
                timers.append(OnTimeTimer(after: startDelay + clipEnd - seek) { player.stop() })
            }
        }
        onStart(PlaybackStart(hostTime: start - seek, mediaRate: 1 / audioDurationScale))
        let duration = playable.loaded.duration(playing: options.haptics)
        timers.append(OnTimeTimer(after: startDelay + duration) { self.complete() })
    }

    /// Stops playing and completes.
    func abort() {
        stopHapticPlayers()
        complete()
    }

    private func stopHapticPlayers() {
        for hapticPlayer in hapticPlayers {
            try? hapticPlayer.stop(atTime: CHHapticTimeImmediate)
        }
    }

    private func complete() {
        timers.forEach { $0.cancel() }
        timers = []
        hapticPlayers = []
        for (player, index, _) in audio {
            playable?.giveBack(player, for: index)
        }
        audio = []
        let completion = self.completion
        self.completion = nil
        completion?()
    }
}

/// - Returns: Whether `hapticEngine` runs, which it starts unless it does
private func started(_ hapticEngine: CHHapticEngine) -> Bool {
    do {
        try hapticEngine.start()
        return true
    } catch {
        logger.error("Failed to start the haptic engine: \(String(describing: error), privacy: .public)")
        return false
    }
}

/// - Returns: Players of `patterns`, not started yet
/// - Throws: If Core Haptics can't play them, such as their audio if it doesn't fit in what Core
///   Haptics holds
private func makePlayers(of patterns: [CHHapticPattern], on hapticEngine: CHHapticEngine) throws -> [CHHapticPatternPlayer] {
    // Advanced players, as the curves of Hapticlabs Studio's exports jump where what they play
    // meets, and on newer iPhones (iPhone 16, iOS 26.5) the standard player then stops applying
    // the curve to the events that start later, playing them louder or lower than they should
    try patterns.map { try hapticEngine.makeAdvancedPlayer(with: $0) }
}
#endif
