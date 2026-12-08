import Foundation

/// The audio of a media clip, extracted to play along with the haptics.
struct LoadedAudio: Equatable, Sendable {
    let clip: MediaClip
    /// The audio as a WAV file
    let file: URL
    /// What the clip's link sets the volume to, from 0 to `fullVolume`
    let linkVolume: Float
    /// How long the audio in `file` lasts, in seconds
    let fileDuration: TimeInterval

    /// - Returns: When the clip starts in a playback playing with `options`, in seconds of the
    ///   playback
    func start(playing options: HapticsOptions) -> TimeInterval {
        clip.start * options.durationScale
    }

    /// - Returns: When the clip ends in a playback playing with `options`, in seconds of the
    ///   playback: where its audio, stretched as far as `audioDurationScales` go, ends, or where
    ///   the clip cuts it off
    func end(playing options: HapticsOptions) -> TimeInterval {
        let cutoff = (clip.duration ?? .infinity) * options.durationScale
        return start(playing: options) + min(fileDuration * options.audioDurationScale, cutoff)
    }

    /// - Returns: The volume the audio plays at in a playback with `audioVolume`, from 0 to 1
    func volume(playing audioVolume: Float) -> Float {
        linkVolume * Float(clip.volume) * audioVolume
    }

    /// - Returns: The event that plays the audio in a Core Haptics pattern that starts with a
    ///   playback playing with `options`, or nil where Core Haptics can't play it so: where
    ///   `durationScale` stretches the audio, as its players don't, and where the playback starts
    ///   after the clip does, as they play nothing of audio that started before them
    func coreHapticsEvent(playing options: PlaybackOptions) -> CoreHapticsAudioEvent? {
        let haptics = options.haptics
        let start = start(playing: haptics)
        guard haptics.durationScale == 1, start >= haptics.seek else {
            return nil
        }
        let duration = end(playing: haptics) - start
        return CoreHapticsAudioEvent(
            time: start - haptics.seek,
            duration: duration < fileDuration ? duration : nil,
            volume: volume(playing: options.audioVolume)
        )
    }
}

/// An event of a Core Haptics pattern that plays the audio of a media clip.
struct CoreHapticsAudioEvent: Equatable, Sendable {
    /// Seconds since the start of the pattern
    var time: TimeInterval
    /// How long the audio plays before the clip cuts it off, in seconds. Nil to play all of it
    var duration: TimeInterval?
    /// From 0 to 1
    var volume: Float
}
