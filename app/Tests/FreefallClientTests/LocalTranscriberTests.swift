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

struct SpeechBubbleTimingTests {
    @Test func aFrameClockBehindTheBubbleShowsNothingInsteadOfCrashing() {
        let b = BuddyModel.Bubble(text: "Live needs a Gemini or OpenAI key.", style: .say, start: 100)
        #expect(b.visible(at: 99.98) == 0)  // the frame time can trail `start`
        #expect(b.visible(at: 100 + 10) == b.text.count)
        #expect(String(b.text.prefix(b.visible(at: 99.5))).isEmpty)
    }
}
