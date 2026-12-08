@testable import HapticsEngine
import XCTest

final class MediaVolumeTests: XCTestCase {
    /// Asserts that splitting the volume off `link` leaves `expectedLink` and reads `expectedVolume`.
    private func assertSplits(
        _ link: String,
        into expectedLink: String,
        volume expectedVolume: Float,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let (linkWithoutVolume, volume) = splitVolume(of: link)

        XCTAssertEqual(linkWithoutVolume, expectedLink, file: file, line: line)
        XCTAssertEqual(volume, expectedVolume, file: file, line: line)
    }

    func testReadsTheVolumeAndRemovesItFromTheLink() {
        assertSplits("https://example.com/media.mp4?hl_volume=0.5", into: "https://example.com/media.mp4", volume: 0.5)
    }

    func testKeepsOtherParametersAndTheFragmentInOrder() {
        assertSplits(
            "https://example.com/media.mp4?a=1&hl_volume=0.25&b=2#t=3",
            into: "https://example.com/media.mp4?a=1&b=2#t=3",
            volume: 0.25
        )
        assertSplits("https://example.com/media.mp4?hl_volume=0#t=3", into: "https://example.com/media.mp4#t=3", volume: 0)
    }

    func testReadsTheFirstOfSeveralVolumesAndRemovesAll() {
        assertSplits("https://example.com/media.mp4?hl_volume=0.2&hl_volume=0.8", into: "https://example.com/media.mp4", volume: 0.2)
    }

    func testLeavesLinksWithoutVolumeAsTheyAre() {
        let links = [
            "https://example.com/media.mp4",
            "https://example.com/media.mp4?a=1",
            "https://example.com/media.mp4?a=1#hl_volume=0.5",
            "https://example.com/media.mp4?not_hl_volume=0.5",
            "https://example.com/media.mp4?hl_volume_2=0.5",
            "https://example.com/hl_volume=0.5.mp4",
        ]

        for link in links {
            assertSplits(link, into: link, volume: fullVolume)
        }
    }

    func testClampsVolumesToTheRangeFromSilenceToFullVolume() {
        assertSplits("https://example.com/a.mp4?hl_volume=7", into: "https://example.com/a.mp4", volume: fullVolume)
        assertSplits("https://example.com/a.mp4?hl_volume=-1", into: "https://example.com/a.mp4", volume: 0)
    }

    func testPlaysAtFullVolumeForVolumesThatAreNotNumbers() {
        for value in ["", "loud", "NaN", "Infinity", "-Infinity"] {
            assertSplits("https://example.com/a.mp4?hl_volume=\(value)", into: "https://example.com/a.mp4", volume: fullVolume)
        }
        assertSplits("https://example.com/a.mp4?hl_volume", into: "https://example.com/a.mp4", volume: fullVolume)
    }
}
