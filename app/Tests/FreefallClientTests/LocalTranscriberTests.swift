import Foundation
import Testing
@testable import FreefallClient

struct LocalTranscriberTests {
    @Test func pcmChunksBecomeRecognizerBuffers() throws {
        let samples: [Int16] = [0, 1, -1, 32767, -32768, 1234]
        let buf = try #require(LocalTranscriber.buffer(PCMChunker.littleEndian(samples)))
        #expect(buf.format.sampleRate == 24_000 && buf.format.channelCount == 1)
        #expect(Int(buf.frameLength) == samples.count)
        let out = (0..<samples.count).map { buf.int16ChannelData![0][$0] }
        #expect(out == samples)
        #expect(LocalTranscriber.buffer(Data()) == nil)
    }
}
