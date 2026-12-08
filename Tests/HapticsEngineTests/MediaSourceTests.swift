@testable import HapticsEngine
import XCTest

final class MediaSourceTests: XCTestCase {
    private let resourceFile = FileLocation.resource("haptics/effect.ahap")
    private let fileSystemFile = FileLocation.fileSystem("/data/haptics/effect.ahap")

    func testLocatesFilesByAbsolutePathsInTheFilesystem() {
        XCTAssertEqual(fileLocation(of: "/data/haptics/effect.ahap"), fileSystemFile)
    }

    func testLocatesFilesByRelativePathsInTheResources() {
        XCTAssertEqual(fileLocation(of: "./haptics/effect.ahap"), resourceFile)
    }

    func testReadsResourcesFromTheResourcesDirectory() {
        let resources = URL(fileURLWithPath: "/app/resources")

        XCTAssertEqual(resourceFile.url(in: resources).path, "/app/resources/haptics/effect.ahap")
        XCTAssertEqual(fileSystemFile.url(in: resources).path, "/data/haptics/effect.ahap")
    }

    func testStreamsHttpUrls() {
        let url = "HTTPS://example.com/media.mp4"

        XCTAssertEqual(mediaSource(of: url, relativeTo: resourceFile), .url(url))
    }

    func testReadsFileUrlsFromTheFilesystem() {
        XCTAssertEqual(
            mediaSource(of: "file:///var/mobile/my%20media.mp4", relativeTo: resourceFile),
            .file(.fileSystem("/var/mobile/my media.mp4"))
        )
    }

    func testReadsAbsolutePathsFromTheFilesystem() {
        XCTAssertEqual(
            mediaSource(of: "/var/mobile/media.mp4", relativeTo: resourceFile),
            .file(.fileSystem("/var/mobile/media.mp4"))
        )
    }

    func testResolvesRelativePathsAgainstTheDirectoryOfFilesInTheResources() {
        XCTAssertEqual(mediaSource(of: "media.mp4", relativeTo: resourceFile), .file(.resource("haptics/media.mp4")))
        XCTAssertEqual(mediaSource(of: "../media/clip.mp4", relativeTo: resourceFile), .file(.resource("media/clip.mp4")))
        XCTAssertEqual(mediaSource(of: "media.mp4", relativeTo: .resource("effect.ahap")), .file(.resource("media.mp4")))
    }

    func testResolvesRelativePathsAgainstTheDirectoryOfFilesInTheFilesystem() {
        XCTAssertEqual(mediaSource(of: "media.mp4", relativeTo: fileSystemFile), .file(.fileSystem("/data/haptics/media.mp4")))
        XCTAssertEqual(mediaSource(of: "../media/clip.mp4", relativeTo: fileSystemFile), .file(.fileSystem("/data/media/clip.mp4")))
    }

    func testIgnoresLinksThatAreNeitherUrlsNorPaths() {
        XCTAssertNil(mediaSource(of: "ipod-library://item/item.mp3?id=1", relativeTo: resourceFile))
        XCTAssertNil(mediaSource(of: "", relativeTo: resourceFile))
    }

    func testReadsTheVolumeOfHttpUrlsAndFileUrlsFromTheirQuery() {
        XCTAssertEqual(
            linkedMedia(of: "https://example.com/media.mp4?a=1&hl_volume=0.5", relativeTo: resourceFile),
            LinkedMedia(source: .url("https://example.com/media.mp4?a=1"), volume: 0.5)
        )
        XCTAssertEqual(
            linkedMedia(of: "file:///var/mobile/my%20media.mp4?hl_volume=0.25", relativeTo: resourceFile),
            LinkedMedia(source: .file(.fileSystem("/var/mobile/my media.mp4")), volume: 0.25)
        )
    }

    func testPlaysMediaWithoutVolumeAtFullVolume() {
        XCTAssertEqual(
            linkedMedia(of: "https://example.com/media.mp4", relativeTo: resourceFile),
            LinkedMedia(source: .url("https://example.com/media.mp4"), volume: fullVolume)
        )
    }

    func testReadsNoVolumeFromPaths() {
        XCTAssertEqual(
            linkedMedia(of: "/var/mobile/media.mp4?hl_volume=0.5", relativeTo: resourceFile),
            LinkedMedia(source: .file(.fileSystem("/var/mobile/media.mp4?hl_volume=0.5")), volume: fullVolume)
        )
        XCTAssertEqual(
            linkedMedia(of: "media.mp4?hl_volume=0.5", relativeTo: resourceFile),
            LinkedMedia(source: .file(.resource("haptics/media.mp4?hl_volume=0.5")), volume: fullVolume)
        )
    }

    func testIgnoresLinksWithVolumesThatAreNeitherUrlsNorPaths() {
        XCTAssertNil(linkedMedia(of: "ipod-library://item/item.mp3?hl_volume=0.5", relativeTo: resourceFile))
    }

    func testNormalizesPathsLikeTheFilesystem() {
        XCTAssertEqual(normalized("a/./b/../c"), "a/c")
        XCTAssertEqual(normalized("../../a"), "../../a")
        XCTAssertEqual(normalized("/../a//b/"), "/a/b")
    }

    func testTellsMediaApartByKindAndLocation() {
        let media: [MediaSource] = [.url("media.mp4"), .file(.resource("media.mp4")), .file(.fileSystem("media.mp4"))]

        XCTAssertEqual(Set(media.map(\.cacheKey)).count, media.count)
        XCTAssertEqual(Set(media.map(\.path)), ["media.mp4"])
    }
}
