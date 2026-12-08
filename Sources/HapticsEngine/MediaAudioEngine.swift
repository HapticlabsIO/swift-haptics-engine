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
    /// The audio files registered with the engine, with how many playbacks play each. Core Haptics
    /// gives a file that is registered already its ID again, so playbacks share it
    private var registeredAudio: [URL: (id: CHHapticAudioResourceID, playbacks: Int)] = [:]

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
    }

    /// Registers `file` for a playback's players, unless it is already, until the playback
    /// releases it with `releaseAudio(_:)`.
    ///
    /// Core Haptics holds about 4 MB of audio at once in a process, which a playback's audio may
    /// not fit in, so playbacks only hold theirs while they play.
    ///
    /// - Returns: The ID of the registered audio, or nil if the engine refuses it
    func retainAudio(_ file: URL) -> CHHapticAudioResourceID? {
        if let registered = registeredAudio[file] {
            registeredAudio[file] = (registered.id, registered.playbacks + 1)
            return registered.id
        }
        do {
            let id = try hapticEngine.registerAudioResource(file, options: [:])
            registeredAudio[file] = (id, 1)
            return id
        } catch {
            logger.info("Core Haptics can't play the audio \(file.path, privacy: .public), so another player plays it: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Unregisters `file` once the last playback that registered it with `retainAudio(_:)`
    /// releases it.
    func releaseAudio(_ file: URL) {
        guard let registered = registeredAudio[file] else {
            return
        }
        if registered.playbacks > 1 {
            registeredAudio[file] = (registered.id, registered.playbacks - 1)
            return
        }
        registeredAudio[file] = nil
        // Fails harmlessly if the engine reset, which dropped it
        try? hapticEngine.unregisterAudioResource(registered.id)
    }
}
#endif
