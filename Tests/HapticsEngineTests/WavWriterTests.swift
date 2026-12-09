import Foundation
@testable import HapticsEngine
import XCTest

final class WavWriterTests: XCTestCase {
    private func pcm(_ samples: Int16...) -> Data {
        Data(samples.flatMap { sample in withUnsafeBytes(of: sample.littleEndian, Array.init) })
    }

    private func write(pcmChannelCount: Int, _ chunks: Data...) throws -> Data {
        let file = try makeTemporaryDirectory().appendingPathComponent("audio.wav")
        let writer = try WavWriter(file: file, sampleRate: 44100, pcmChannelCount: pcmChannelCount)
        for chunk in chunks {
            try writer.write(chunk)
        }
        try writer.close()
        return try Data(contentsOf: file)
    }

    func testWritesAPcmWavHeader() throws {
        let wav = try write(pcmChannelCount: 2, pcm(1, 2), pcm(3, 4))

        XCTAssertEqual(wav.ascii(at: 0), "RIFF")
        XCTAssertEqual(wav.uint32(at: 4), 36 + 8)
        XCTAssertEqual(wav.ascii(at: 8), "WAVE")
        XCTAssertEqual(wav.ascii(at: 12), "fmt ")
        XCTAssertEqual(wav.uint32(at: 16), 16)
        XCTAssertEqual(wav.uint16(at: 20), 1)
        XCTAssertEqual(wav.uint16(at: 22), 2)
        XCTAssertEqual(wav.uint32(at: 24), 44100)
        XCTAssertEqual(wav.uint32(at: 28), 44100 * 4)
        XCTAssertEqual(wav.uint16(at: 32), 4)
        XCTAssertEqual(wav.uint16(at: 34), 16)
        XCTAssertEqual(wav.ascii(at: 36), "data")
        XCTAssertEqual(wav.uint32(at: 40), 8)
        XCTAssertEqual(wav.dropFirst(44), pcm(1, 2, 3, 4))
    }

    func testKeepsTheFirstTwoChannels() throws {
        let wav = try write(pcmChannelCount: 3, pcm(1, 2, 3, 4, 5, 6))

        XCTAssertEqual(wav.uint16(at: 22), 2)
        XCTAssertEqual(wav.uint32(at: 40), 8)
        XCTAssertEqual(wav.dropFirst(44), pcm(1, 2, 4, 5))
    }

    func testKeepsMonoAsIs() throws {
        let wav = try write(pcmChannelCount: 1, pcm(7, 8))

        XCTAssertEqual(wav.uint16(at: 22), 1)
        XCTAssertEqual(wav.uint32(at: 28), 44100 * 2)
        XCTAssertEqual(wav.dropFirst(44), pcm(7, 8))
    }
}

private extension Data {
    func ascii(at offset: Int) -> String {
        String(decoding: self[offset..<offset + 4], as: UTF8.self)
    }

    func uint16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16
    }
}
