#if canImport(AVFoundation) && canImport(CoreHaptics)
import AVFoundation
import CoreHaptics

/// A loaded haptic file with what plays it.
@MainActor
final class PlayableHaptics {
    let loaded: LoadedHaptics
    /// The haptics as `loaded.hapticsOptions` play them, as patterns to play together
    let hapticPatterns: [CHHapticPattern]
    /// Players prepared to play each of `loaded.audio`, by its index, which playbacks take and
    /// give back. One per audio to begin with, so that the first playback starts right away
    private var idleAudioPlayers: [Int: [AVAudioPlayer]] = [:]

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
    private var hapticPlayers: [CHHapticPatternPlayer] = []
    private var playable: PlayableHaptics?
    /// The audio players taken from `playable`, with the volume each plays at unless muted
    private var audio: [(player: AVAudioPlayer, index: Int, volume: Float)] = []
    private var timers: [Task<Void, Never>] = []

    /// Whether the media's audio is silent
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
    /// - Parameter hapticPatterns: The haptics of `playable` as `options` play them
    func start(_ playable: PlayableHaptics, hapticPatterns: [CHHapticPattern], options: PlaybackOptions, on hapticEngine: CHHapticEngine?) {
        guard completion != nil else {
            return
        }
        self.playable = playable
        hapticPlayers = startedPlayers(of: hapticPatterns, on: hapticEngine)
        let seek = options.haptics.seek
        let audioDurationScale = options.haptics.audioDurationScale
        for (index, loadedAudio) in playable.loaded.audio.enumerated() {
            let clipStart = loadedAudio.start(playing: options.haptics)
            let clipEnd = loadedAudio.end(playing: options.haptics)
            guard clipEnd > seek, let player = playable.takeAudioPlayer(for: index) else {
                continue
            }
            let volume = loadedAudio.linkVolume * Float(loadedAudio.clip.volume) * options.audioVolume
            player.rate = Float(1 / audioDurationScale)
            player.volume = isAudioMuted ? 0 : volume
            audio.append((player, index, volume))
            if clipStart <= seek {
                player.currentTime = (seek - clipStart) / audioDurationScale
                player.play()
            } else {
                player.play(atTime: player.deviceCurrentTime + clipStart - seek)
            }
            // Where the clip is cut off before its audio ends
            if clipEnd < clipStart + loadedAudio.fileDuration * audioDurationScale {
                timers.append(Task {
                    try? await Task.sleep(nanoseconds: UInt64((clipEnd - seek) * 1_000_000_000))
                    player.stop()
                })
            }
        }
        onStart(PlaybackStart(
            hostTime: CMClockGetTime(CMClockGetHostTimeClock()).seconds - seek,
            mediaRate: 1 / audioDurationScale
        ))
        let duration = playable.loaded.duration(playing: options.haptics)
        timers.append(Task {
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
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

/// - Returns: Players of `patterns`, started together, or none if they can't play
private func startedPlayers(of patterns: [CHHapticPattern], on hapticEngine: CHHapticEngine?) -> [CHHapticPatternPlayer] {
    guard let hapticEngine, !patterns.isEmpty else {
        return []
    }
    do {
        try hapticEngine.start()
        // Advanced players, as the curves of Hapticlabs Studio's exports jump where what they play
        // meets, and on newer iPhones (iPhone 16, iOS 26.5) the standard player then stops applying
        // the curve to the events that start later, playing them louder or lower than they should
        let players = try patterns.map { try hapticEngine.makeAdvancedPlayer(with: $0) }
        for player in players {
            try player.start(atTime: CHHapticTimeImmediate)
        }
        return players
    } catch {
        logger.error("Failed to play the haptics: \(String(describing: error), privacy: .public)")
        return []
    }
}
#endif
