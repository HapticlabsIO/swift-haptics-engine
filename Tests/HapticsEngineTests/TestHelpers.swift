import Foundation
@testable import HapticsEngine
import XCTest

/// - Returns: Where the test resources are: test.mp4, 4 s of stereo AAC with video, and the .test
///   files linking it
func testResourcesDirectory() throws -> URL {
    try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
}

/// - Returns: The bytes of a file in the test resources
func testResource(_ name: String) throws -> Data {
    try Data(contentsOf: testResourcesDirectory().appendingPathComponent(name))
}

extension XCTestCase {
    /// - Returns: A new directory, deleted when the test ends
    func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
}

/// Why a `TestFormat` file can't be decoded.
struct InvalidTestFile: Error {}

/// A format for tests: a text file with a line per thing it plays.
///
/// - `haptics <seconds>`: a continuous event from the start, lasting that long
/// - `transient <seconds>`: a transient at that time
/// - `media <link> [<start> [<duration>]]`: a media clip
/// - `sibling <relative path>`: a file next to it, which has to be readable
/// - `invalid`: can't be decoded
struct TestFormat: HapticFormat {
    var name = ".test"

    func decode(_ source: HapticSource) throws -> HapticContent {
        var events: [HapticEvent] = []
        var media: [MediaClip] = []
        for line in String(decoding: source.bytes, as: UTF8.self).split(separator: "\n") {
            let words = line.split(separator: " ").map(String.init)
            switch words.first {
            case "haptics":
                events.append(HapticEvent(kind: .continuous, time: 0, duration: Double(words[1]) ?? 0))
            case "transient":
                events.append(HapticEvent(kind: .transient, time: Double(words[1]) ?? 0))
            case "media":
                media.append(MediaClip(
                    link: words[1],
                    start: words.count > 2 ? Double(words[2]) ?? 0 : 0,
                    duration: words.count > 3 ? Double(words[3]) : nil
                ))
            case "sibling":
                _ = try source.readSibling(words[1])
            case "invalid":
                throw InvalidTestFile()
            default:
                continue
            }
        }
        return HapticContent(patterns: events.isEmpty ? [] : [HapticPattern(events: events)], media: media)
    }
}
