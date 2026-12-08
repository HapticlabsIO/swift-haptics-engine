#if canImport(AVFoundation) && canImport(CoreHaptics)
import AVFoundation
import CoreHaptics

/// A Core Haptics engine that plays the audio of media along with the haptics, so that both play on
/// its clock, which is the host clock.
///
/// It's apart from the engine that plays haptics only, which starts without the app's audio
/// session. It plays on that session, like `AVAudioPlayer`, so that the session's category, such
/// as `.playback` to play on silent, applies to all media audio.
@MainActor
final class MediaAudioEngine {
    let hapticEngine: CHHapticEngine
    /// Advances whenever the engine resets, which drops the audio registered with it
    private(set) var generation = 0

    /// - Returns: Nil if the engine can't be created
    init?() {
        do {
            #if os(macOS)
            hapticEngine = try CHHapticEngine()
            #else
            hapticEngine = try CHHapticEngine(audioSession: .sharedInstance())
            #endif
        } catch {
            logger.error("Failed to create the engine for media audio: \(String(describing: error), privacy: .public)")
            return nil
        }
        // Each playback starts it again
        hapticEngine.isAutoShutdownEnabled = true
        hapticEngine.resetHandler = { [weak self] in
            Task { @MainActor in
                self?.generation += 1
            }
        }
    }

    /// - Returns: `file` registered for the engine's players, or nil if the engine refuses it
    func register(_ file: URL) -> CoreHapticsAudioResource? {
        do {
            let id = try hapticEngine.registerAudioResource(file, options: [:])
            return CoreHapticsAudioResource(id: id, generation: generation, hapticEngine: hapticEngine)
        } catch {
            logger.info("Core Haptics can't play the audio \(file.path, privacy: .public), so another player plays it: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

/// Audio registered with a `MediaAudioEngine`, until released.
final class CoreHapticsAudioResource {
    let id: CHHapticAudioResourceID
    /// The `MediaAudioEngine.generation` it's registered in
    let generation: Int
    private let hapticEngine: CHHapticEngine

    init(id: CHHapticAudioResourceID, generation: Int, hapticEngine: CHHapticEngine) {
        self.id = id
        self.generation = generation
        self.hapticEngine = hapticEngine
    }

    deinit {
        // Fails harmlessly once the engine reset, which dropped it
        try? hapticEngine.unregisterAudioResource(id)
    }
}
#endif
