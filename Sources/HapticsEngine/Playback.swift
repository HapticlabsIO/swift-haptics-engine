#if canImport(AVFoundation) && canImport(CoreHaptics)
import AVFoundation
import CoreHaptics

/// How far ahead a playback that plays media audio through Core Haptics starts its players, so
/// that its engine starts the haptics and the audio together, on time
private let coreHapticsStartLead: TimeInterval = 0.05

/// A loaded haptic file with what plays it.
@MainActor
final class PlayableHaptics {
    let loaded: LoadedHaptics
    /// The haptics as `loaded.hapticsOptions` play them, as patterns to play together
    let hapticPatterns: [CHHapticPattern]
    /// Players prepared to play each of `loaded.audio`, by its index, which playbacks take and
    /// give back. One per audio to begin with, so that the first playback starts right away
    private var idleAudioPlayers: [Int: [AVAudioPlayer]] = [:]
    /// Each of `loaded.audio` registered with a `MediaAudioEngine` by its index, where the engine
    /// took it
    private var coreHapticsAudio: [Int: CoreHapticsAudioResource] = [:]

    /// Prepares `loaded` to play, leaving out what can't be prepared.
    init(_ loaded: LoadedHaptics) {
        self.loaded = loaded
        hapticPatterns = coreHapticsPatterns(of: loaded.patterns)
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

    /// - Returns: `loaded.audio[index]` registered with `engine`, which registers it unless it is
    ///   since the engine last reset, or nil if the engine refuses it. A refusal isn't final, as
    ///   Core Haptics may take the audio once other audio is unregistered
    func coreHapticsAudio(for index: Int, on engine: MediaAudioEngine) -> CHHapticAudioResourceID? {
        if let registered = coreHapticsAudio[index], registered.generation == engine.generation {
            return registered.id
        }
        coreHapticsAudio[index] = engine.register(loaded.audio[index].file)
        return coreHapticsAudio[index]?.id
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
    /// The Core Haptics players of the haptics, and of the media audio Core Haptics plays
    private var hapticPlayers: [CHHapticPatternPlayer] = []
    /// The player of the media audio Core Haptics plays, if any
    private var coreHapticsAudioPlayer: CHHapticAdvancedPatternPlayer?
    private var playable: PlayableHaptics?
    /// The audio players taken from `playable`, with the volume each plays at unless muted
    private var audio: [(player: AVAudioPlayer, index: Int, volume: Float)] = []
    private var timers: [Task<Void, Never>] = []

    /// Whether the media's audio is silent
    var isAudioMuted: Bool {
        didSet {
            coreHapticsAudioPlayer?.isMuted = isAudioMuted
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
    /// Core Haptics plays the media audio that its players can (see
    /// `LoadedAudio.coreHapticsEvent(playing:)`) on the media audio engine, together with the
    /// haptics, so that both play on one clock. `AVAudioPlayer`s play the rest of the audio. Without
    /// audio for Core Haptics, the haptics play on `hapticEngine`.
    ///
    /// - Parameters:
    ///   - hapticPatterns: The haptics of `playable` as `options` play them
    ///   - mediaAudioEngine: Returns the engine that plays media audio, which it makes the first
    ///     time, or nil if there's none
    func start(
        _ playable: PlayableHaptics,
        hapticPatterns: [CHHapticPattern],
        options: PlaybackOptions,
        on hapticEngine: CHHapticEngine?,
        mediaAudioEngine: () -> MediaAudioEngine?
    ) {
        guard completion != nil else {
            return
        }
        self.playable = playable
        let seek = options.haptics.seek
        let playedAudio = playable.loaded.audio.indices.filter { playable.loaded.audio[$0].end(playing: options.haptics) > seek }
        let coreHapticsEvents = playedAudio.compactMap { index in
            playable.loaded.audio[index].coreHapticsEvent(playing: options).map { (index: index, event: $0) }
        }

        var engine = hapticEngine
        var coreHapticsAudio: [(index: Int, event: CoreHapticsAudioEvent, resource: CHHapticAudioResourceID)] = []
        if !coreHapticsEvents.isEmpty, let mediaAudioEngine = mediaAudioEngine(), started(mediaAudioEngine.hapticEngine) {
            coreHapticsAudio = coreHapticsEvents.compactMap { index, event in
                playable.coreHapticsAudio(for: index, on: mediaAudioEngine).map { (index: index, event: event, resource: $0) }
            }
            if !coreHapticsAudio.isEmpty {
                engine = mediaAudioEngine.hapticEngine
            }
        }
        // On the host clock, which is the engine's, or nil to start right away
        let coreHapticsStart = coreHapticsAudio.isEmpty ? nil : engine.map { $0.currentTime + coreHapticsStartLead }
        hapticPlayers = startedPlayers(of: hapticPatterns, on: engine, at: coreHapticsStart ?? CHHapticTimeImmediate)
        if let engine, let coreHapticsStart {
            coreHapticsAudioPlayer = startedPlayer(
                of: coreHapticsAudio.map { (event: $0.event, resource: $0.resource) },
                on: engine,
                at: coreHapticsStart,
                isMuted: isAudioMuted
            )
            if let coreHapticsAudioPlayer {
                hapticPlayers.append(coreHapticsAudioPlayer)
            }
        }
        let hostTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let start = coreHapticsStart ?? hostTime
        // 0 if starting the players took longer than the lead
        let startDelay = max(start - hostTime, 0)

        let audioDurationScale = options.haptics.audioDurationScale
        let coreHapticsIndices = coreHapticsAudioPlayer == nil ? [] : Set(coreHapticsAudio.map(\.index))
        for index in playedAudio where !coreHapticsIndices.contains(index) {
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
                timers.append(Task {
                    try? await Task.sleep(nanoseconds: UInt64((startDelay + clipEnd - seek) * 1_000_000_000))
                    player.stop()
                })
            }
        }
        onStart(PlaybackStart(hostTime: start - seek, mediaRate: 1 / audioDurationScale))
        let duration = playable.loaded.duration(playing: options.haptics)
        timers.append(Task {
            try? await Task.sleep(nanoseconds: UInt64((startDelay + duration) * 1_000_000_000))
            self.complete()
        })
    }

    /// Stops playing and completes.
    func abort() {
        for hapticPlayer in hapticPlayers {
            try? hapticPlayer.stop(atTime: CHHapticTimeImmediate)
        }
        complete()
    }

    private func complete() {
        timers.forEach { $0.cancel() }
        timers = []
        for (player, index, _) in audio {
            playable?.giveBack(player, for: index)
        }
        audio = []
        let completion = self.completion
        self.completion = nil
        completion?()
    }
}

/// - Returns: The Core Haptics patterns of `patterns`, or none if they can't be created
func coreHapticsPatterns(of patterns: [HapticPattern]) -> [CHHapticPattern] {
    do {
        return try patterns.map { try $0.coreHapticsPattern() }
    } catch {
        logger.error("Failed to create the haptic patterns: \(String(describing: error), privacy: .public)")
        return []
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

/// - Parameter time: When the players start, on the engine's clock, or `CHHapticTimeImmediate`
/// - Returns: Players of `patterns`, started together, or none if they can't play
private func startedPlayers(of patterns: [CHHapticPattern], on hapticEngine: CHHapticEngine?, at time: TimeInterval) -> [CHHapticPatternPlayer] {
    guard let hapticEngine, !patterns.isEmpty, started(hapticEngine) else {
        return []
    }
    do {
        // Advanced players, as the curves of Hapticlabs Studio's exports jump where what they play
        // meets, and on newer iPhones (iPhone 16, iOS 26.5) the standard player then stops applying
        // the curve to the events that start later, playing them louder or lower than they should
        let players = try patterns.map { try hapticEngine.makeAdvancedPlayer(with: $0) }
        for player in players {
            try player.start(atTime: time)
        }
        return players
    } catch {
        logger.error("Failed to play the haptics: \(String(describing: error), privacy: .public)")
        return []
    }
}

/// - Parameters:
///   - audio: Events of audio registered with `hapticEngine`
///   - time: When the player starts, on the engine's clock
/// - Returns: A player of `audio`, started, or nil if it can't play
private func startedPlayer(
    of audio: [(event: CoreHapticsAudioEvent, resource: CHHapticAudioResourceID)],
    on hapticEngine: CHHapticEngine,
    at time: TimeInterval,
    isMuted: Bool
) -> CHHapticAdvancedPatternPlayer? {
    let events = audio.map { event, resource in
        let parameters = [CHHapticEventParameter(parameterID: .audioVolume, value: event.volume)]
        if let duration = event.duration {
            return CHHapticEvent(audioResourceID: resource, parameters: parameters, relativeTime: event.time, duration: duration)
        }
        return CHHapticEvent(audioResourceID: resource, parameters: parameters, relativeTime: event.time)
    }
    do {
        let player = try hapticEngine.makeAdvancedPlayer(with: CHHapticPattern(events: events, parameters: []))
        player.isMuted = isMuted
        try player.start(atTime: time)
        return player
    } catch {
        logger.error("Failed to play media audio through Core Haptics: \(String(describing: error), privacy: .public)")
        return nil
    }
}
#endif
