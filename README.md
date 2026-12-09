# HapticsEngine

`HapticsEngine` plays haptic files on iOS: haptics with Core Haptics, together with the audio of linked media such as videos. Players of file formats build on it, such as [`HapticlabsPlayer`](https://github.com/HapticlabsIO/swift-hapticlabs-player) for .ahap files. A player decodes its format, and the engine plays, mixes and caches. An app's players share one engine, so their playbacks mix and their files are loaded once. It's the iOS counterpart of [android-haptics-engine](https://github.com/HapticlabsIO/android-haptics-engine).

## Installation

Apps get the engine with a player, which depends on it. Add it yourself only to play a format of your own: with Swift Package Manager, in Xcode under File > Add Package Dependencies, or in your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/HapticlabsIO/swift-haptics-engine.git", from: "0.1.0"),
],
```

and add the `HapticsEngine` product to your target. It needs iOS 15 or later.

With CocoaPods, such as in React Native apps, add the pod to your `Podfile` instead. It isn't on CocoaPods trunk, so take it from its git tag:

```ruby
pod 'HapticsEngine', :git => 'https://github.com/HapticlabsIO/swift-haptics-engine.git', :tag => 'v0.1.0'
```

The pod builds the same sources as the package, from [HapticsEngine.podspec](HapticsEngine.podspec).

Media from `http` URLs needs an [App Transport Security exception](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity).

## Playing a format

Implement `HapticFormat` and subclass `HapticPlayer` with it, one instance per app:

```swift
struct MyFormat: HapticFormat {
    let name = ".my"

    func decode(_ source: HapticSource) throws -> HapticContent {
        HapticContent(patterns: patterns(of: source.bytes))
    }
}

@MainActor
final class MyPlayer: HapticPlayer {
    static let shared = MyPlayer(format: MyFormat())
}
```

`decode` is called off the main actor. `source.readSibling(_:)` reads the files a haptic file refers to, next to it. To test a format without a player, `HapticSource(bytes:path:resourcesDirectory:)` makes a source from a file read by other means, with the directory its paths in the resources are in. `decode` returns what a file plays, as a `HapticContent`, whose times are in seconds:

- `patterns`: The haptics, as `HapticPattern`s, which Core Haptics plays together. A pattern is what an .ahap file holds: `events`, and the `parameterCurves` and `dynamicParameters` that change how all of them play.
  - A `HapticEvent` is a `transient`, a brief impulse like a tap, or `continuous`, a vibration lasting its `duration`, 30 s at most, shaped by an envelope: `attackTime`, `decayTime`, `releaseTime` and `isSustained`, as Core Haptics has them. Its `intensity` from 0 to 1 is how strong it plays, and its `sharpness` from 0 to 1 is where in the range of the device's actuator.
  - A `ControlParameter` is at its `neutralValue` until a `DynamicParameter` sets it, or a `ParameterCurve` ramps it linearly from control point to control point and then holds the last, jumping where two points share a time. `hapticIntensity` multiplies the intensity of the events, from 0 to 1. `hapticSharpness` adds to the sharpness of continuous events, from -1 to 1, and `hapticAttackTime`, `hapticDecayTime` and `hapticReleaseTime` to their envelopes. Transients keep their own sharpness, as in Core Haptics.
  - Patterns play as Core Haptics plays them: there's no mixing or rendering of their own, so what a format can say, a device plays as it does an .ahap file. Return as few patterns as the format needs.
- `media`: `MediaClip`s, each a [link](#media) with when it starts, how long it plays and its volume. Each plays from its start, and is cut off at its duration.

## How haptics play

Each pattern plays on a Core Haptics advanced pattern player, which plays curves that jump, and Core Haptics mixes the patterns of a playback with those of the playbacks playing already, of any of the app's players. On devices without haptics, such as iPads, the media's audio plays alone; `supportsHaptics` tells which it is.

Core Haptics plays a clip's audio in the same player as the haptics, if it can: if `durationScale` is 1, the playback starts at or before the clip, the clip doesn't cut the audio off, and the audio fits in what Core Haptics holds at once: about 4 MB across all playbacks and preloaded files, some 23 s of 16-bit 44.1 kHz stereo, for which preloaded files make room as [`preload`](#func-preload) describes. Otherwise `AVAudioPlayer` plays it, started along with the haptics. Both players play in your app's audio session. To play media audio while the device is muted, for instance, set the `AVAudioSession` category to `.playback`.

## Media

A `MediaClip`'s link is one of:

- an http(s) URL, such as `https://example.com/video.mp4`
- a file URL, such as `file:///var/mobile/video.mp4`
- an absolute path in the filesystem, such as `/var/mobile/video.mp4`
- a path relative to the haptic file's directory, such as `video.mp4` or `../media/video.mp4`. For a haptic file in the app's resources, it's a path in the resources, otherwise in the filesystem.

Links with other schemes, such as `ipod-library://`, are ignored. The media's first audio track plays along with the haptics, from where [`play`](#func-play) seeks to.

The media's audio plays at the volume in the `hl_volume` query parameter of an http(s) URL or a file URL, such as `https://example.com/video.mp4?hl_volume=0.5`, times the clip's `volume`. It's a number from 0 for silence to 1 for the media's own volume, which is the default. Greater numbers play at 1, and values that aren't numbers are ignored. The parameter isn't sent to servers of media, and isn't part of `mediaPaths` in the [metadata](#func-getmetadata). Paths can't set a volume, as their names may contain a "?". Different volumes of the same media share its extracted audio.

If the media can't be reached or read, the haptics play alone.

## Caching

- **Extracted media audio:** Kept as WAV files in the app's caches directory, so it's extracted once and reused across app restarts. It's named by a hash of the media's location, so files linking the same media share it, whichever of the app's players plays them. If the media at a location changes, call `clearCache()`. iOS may delete the caches directory when storage runs low, and the audio is extracted again then.
- **Media:** Read in place from files. To extract its audio, media at URLs is downloaded to a temporary file, which is deleted afterwards. Reading metadata streams a little of it.
- **Haptic patterns and prepared players:** Kept in memory only, by `preload` until `unload`. Core Haptics players count towards the ~4 MB of audio Core Haptics holds at once, so the oldest kept ones make room for new ones, see [`preload`](#func-preload).

## `HapticPlayer`

Call it from the main actor. Players of formats, such as `HapticlabsPlayer`, inherit its members.

### `func play`

```swift
func play(
    path: String,
    seek: TimeInterval = 0,
    amplitudeScale: Double = 1,
    frequencyOffset: Double = 0,
    durationScale: Double = 1,
    audioVolume: Double = 1,
    onStart: @escaping @MainActor (PlaybackStart) -> Void = { _ in },
    completion: @escaping @MainActor () -> Void
) -> @MainActor () -> Void
```

Plays a haptic file, such as `let abort = player.play(path: path, seek: 2, durationScale: 2) { … }`.

- **Parameters:**
  - `path`: The path to the haptic file. Can be an absolute path in the filesystem or a path in the app's resources.
  - `seek`: Where to start playing, in seconds after the start of the playback, whose haptics and audio `durationScale` stretched. The haptics and audio start part-way through there, except transients, which only play if they start there or later.
  - `amplitudeScale`: What to multiply the intensity of the haptics with, up to full scale. 0 or more.
  - `frequencyOffset`: What to add to the sharpness of the haptics, from -1 to 1. It stays from 0 to 1.
  - `durationScale`: What to multiply the durations of the haptics with, such as `2` to play them half as fast. More than 0. Transients stay transients. Stretches the media's audio too, by 0.5 to 2.
  - `audioVolume`: The volume of the media's audio, from 0 for silence to 1 for the [volume its link sets](#media), times its clip's.
  - `onStart`: Called when the playback starts, unless it's aborted before. Its `PlaybackStart` has the time of the host time clock (`CMClockGetHostTimeClock()`), in seconds, at which the start of the playback played, or would have had it not been sought past, and how fast the media plays (`mediaRate`, 1 unless `durationScale` stretched its audio). `mediaPosition(atHostTime:)` is where in the media the playback is then. Start what plays along with the playback here, such as the [video of its media](#video-views).
  - `completion`: Called when the playback is complete or aborted.
- **Returns:** A closure that aborts the playback.
- **Precondition:** The parameters are within their ranges.
- **Behavior:**
  - The scales and the offset change the haptics, as [below](#how-the-options-change-the-haptics). `durationScale` also stretches the media's audio, keeping its pitch, so that both play in sync. The audio stretches by 0.5 to 2 at most, as far as `AVAudioPlayer` does: with a `durationScale` beyond that, the haptics and media drift apart. Otherwise the media plays at its own pitch and volume.
  - Plays along with the playbacks playing already, of any of the app's players: Core Haptics mixes their haptics, and their media's audio plays together.
  - Plays right away if the file is preloaded, on the Core Haptics players kept for it unless it's playing already or plays with options other than the defaults. With a `seek` or scales other than the defaults, it turns the haptics into patterns in the background first.
  - Otherwise loads it in the background first, like `preload`, without keeping it in memory.
  - Completes after the [duration](#func-getmetadata) `getMetadata` reports, taking the durations of the media's extracted audio and of the haptics as `durationScale` stretches them, minus `seek`.
  - If the media can't be reached or read, plays the haptics alone. Files that can't be read play nothing and complete right away.

#### How the options change the haptics

The options change the patterns a file decodes to, which then play as Core Haptics plays them:

- `amplitudeScale` multiplies the intensity of each event, up to full scale. Above 1, it also multiplies the intensity control, up to full scale, so that haptics that carry their amplitude in the control scale too, as [Hapticlabs Studio](https://www.hapticlabs.io/) exports them: at any time, their intensity is in the events or in the control, and the other is at full scale, so they scale exactly. Where both are below full scale at once, the haptics scale by more.
- `frequencyOffset` adds to the sharpness of transients, and to the sharpness control, which changes continuous events, within their ranges. Where nothing sets the control from the start, the offset does.
- `durationScale` stretches the times and durations of the events, and the times of the curves and parameters. Transients stay transients, and envelopes take the time they take. Continuous events end at 30 s, where Core Haptics ends them.
- `seek` drops the transients before it, and the continuous events that ended by then. Continuous events that started before play on from there, without their attack. The controls start where the curves and parameters had them at the seek, and change on from there.

### `func getMetadata`

```swift
func getMetadata(path: String, completion: @escaping @MainActor (HapticMetadata?) -> Void)
```

Gets what a haptic file plays.

- **Parameters:**
  - `path`: The path to the haptic file. Can be an absolute path in the filesystem or a path in the app's resources.
  - `completion`: Called with the metadata, or with `nil` if the file can't be read.
- **Behavior:**
  - Reads the file and the metadata of its media in the background, streaming a little of media at URLs. Doesn't wait for files that are loading.
  - `HapticMetadata` has:
    - `mediaPaths: [String]`: The [linked media](#media), in the order they start, each as an http(s) URL, an absolute path in the filesystem or a path in the app's resources. `mediaPath` is the first, or `nil` if there is none.
    - `duration: TimeInterval`: How long the file plays in seconds, until both its haptics and its media end. The haptics end where Core Haptics ends them, after the release of a continuous event, where it tells (iOS 16 and later), otherwise with their last event.
    - `referencesAudio: Bool`, `referencesVideo: Bool`: Whether any of the media has audio and video.
  - If the media can't be reached or read, the duration is the haptics', and the media has neither audio nor video.

### `func preload`

```swift
func preload(path: String, completion: @escaping @MainActor () -> Void = {})
```

Preloads a haptic file for low-latency playback.

- **Parameters:**
  - `path`: The path to the haptic file. Can be an absolute path in the filesystem or a path in the app's resources.
  - `completion`: Called once the file is loaded, right away if it's preloaded already. From then on `play` starts right away.
- **Behavior:**
  - Loads the file in the background. Extracts its media's audio unless it's cached.
  - Keeps what it loaded in memory until `unload` or `unloadAll`, with Core Haptics players made for it, so that `play` with the default `seek`, scales and `audioVolume` starts without making them, which takes some 10 to 40 ms with audio. A playback takes them and, once it completes, gives them back. It also starts the engine they play on, which otherwise the first `play` would wait up to some 150 ms for, until it stops again after about 2 minutes idle.
  - Core Haptics holds about 4 MB of media audio at once, across the app. Whenever a preload or a playback needs room for its audio, the kept players that hold audio are released, those kept the longest first, until it fits. Their file stays preloaded and plays as if it weren't the next time, after which its players are kept again. A file whose audio can't fit even alone releases them all once, after which its audio plays on `AVAudioPlayer`, until `clearCache`.
  - Preloading a file whose media audio Core Haptics plays uses your app's audio session, as playing it does. With a category that doesn't mix with other apps' audio, such as the default one, that stops their music.

### `func unload(path: String)`

Unloads a haptic file previously loaded with `preload`. Its cached files stay on disk.

### `func unloadAll()`

Unloads all files of the player's format previously loaded with `preload`. Their cached files stay on disk. The files of the app's players of other formats stay loaded.

### `func clearCache()`

Deletes the extracted media audio from disk, in the background: that of all the app's players, which share the cache. First unloads the files preloaded with it and cancels preloads in progress. These files extract their media's audio again when they play or preload next.

### `var supportsHaptics: Bool`

Whether the device plays haptics. Where it doesn't, such as on an iPad, the media's audio plays alone.

### `var isHapticsMuted: Bool`, `var isAudioMuted: Bool`

Whether the haptics, or the media audio, of all the app's players are silent. Playbacks go on meanwhile, and the other plays on. Both are `false` to begin with. While Core Haptics plays media audio, it fades the haptics out, and back in, over about a second.

## Video views

Players play the audio of linked media, not its video. The separate product and pod `HapticsEngineVideo`, released along with `HapticsEngine` from the same tag, shows the video in sync with a playback of any player. With CocoaPods, add `pod 'HapticsEngineVideo', :git => 'https://github.com/HapticlabsIO/swift-haptics-engine.git', :tag => 'v0.1.0'` next to `HapticsEngine`.

- `HapticVideoView` is a `UIView` that shows a video, muted, still at its start. Set its `source` to a file or http(s) URL, and its `onLoad` and `onError` to learn when the video is loaded or failed to load. `playAlong(_:)` plays it from where the playback that started then is, at its media's rate, `rewind()` stops it at its start, and `pause()` stops it where it is, until `playAlong(_:)` plays it along again, such as with a playback that resumes from there. Its `resizeMode` is `.contain` by default, which shows all of the video with bars where its aspect ratio differs from the view's, or `.cover`, which fills the view and crops the video. With `loop` it plays on repeat by itself once loaded and while it's in a window, such as for a background, and ignores `playAlong(_:)` and `rewind()`; `paused` holds a looping video where it is.
- `PlayAlongGroup` plays its members, such as `HapticVideoView`s, along with the latest playback passed to `playAlong(_:)`, which returns what rewinds them once that playback ended, unless a later one started meanwhile. Views added while a playback plays join it from where it is.
- `HapticPlayer.playLooping(path:seek:...:along:onStart:completion:)` plays a file on repeat with a view playing along. It takes `play`'s options, and each round lasts until both its playback and the view's video ended, so the longer of the two sets the loop's length. The next round then plays both from the start; only the first starts from `seek`. It plays until aborted, which leaves the view where it is, so stop it in `completion`. Preload the file, or each round loads it before it starts. It plays along anything that conforms to `PlaysAlong`, which can tell its `duration`; `HapticVideoView`'s is its video's, once loaded.

```swift
let videoViews = PlayAlongGroup()
videoViews.add(videoView)
var stopVideo: @MainActor () -> Void = {}
let abort = player.play(path: path, onStart: { stopVideo = videoViews.playAlong($0) }) { stopVideo() }

let abortLoop = player.playLooping(path: path, along: videoView) { videoView.pause() }
```

The video plays on the host time clock, set so that it's where the playback is a moment after it starts or joins, and then runs on. Frames it can't show in time are skipped rather than delaying the rest. Videos at URLs stream, and may fall behind while they buffer.

## Development

- `swift test` on macOS runs all tests. They cover the pattern model, scaling and seeking patterns, Core Haptics patterns, links and volumes, the cache, WAV writing, playback starts, loading, streaming, metadata, playback and playing along.
- Elsewhere, such as on Linux, `docker run --rm -v "$PWD:/src" -w /src swift:6.1-noble swift test` runs the tests that don't need Apple's frameworks.
- [The CI workflow](.github/workflows/ci.yml) runs the tests on macOS and builds the package and the pods for iOS for each pull request to `main`.

## Releasing

Swift packages are released by their git tags. Bump the version in [HapticsEngine.podspec](HapticsEngine.podspec), and to the same in [HapticsEngineVideo.podspec](HapticsEngineVideo.podspec), in a pull request. When it lands on `main`, [the release workflow](.github/workflows/release.yml) tags that commit with the version and a `v` prefix, such as `v0.1.0`, and creates a GitHub release for it. Running the workflow manually on `main` releases a version that is in the podspec already, such as the first one.
