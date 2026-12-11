import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import UltraMacCore

@Suite struct MediaFileOptimiserTests {
    /// Writes a one-second 320x240 H.264 `.mov` of solid frames.
    private func writeVideo(to url: URL, frames: Int = 30) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let deadline = ContinuousClock.now + .seconds(20)
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData {
                if ContinuousClock.now > deadline { throw CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            _ = CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let pixels = buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(pixels, [])
            if let base = CVPixelBufferGetBaseAddress(pixels) {
                memset(base, 0x80, CVPixelBufferGetDataSize(pixels))
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Writes one second of a 440 Hz tone as 16-bit 44.1 kHz mono WAV.
    private func writeTone(to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100) else {
            throw CocoaError(.fileWriteUnknown)
        }
        buffer.frameLength = 44_100
        if let channel = buffer.floatChannelData?[0] {
            for index in 0..<44_100 {
                channel[index] = Float(sin(Double(index) * 2 * .pi * 440 / 44_100)) * 0.5
            }
        }
        try file.write(from: buffer)
        file.close()
    }

    /// Runs `optimise` and returns the skip reason, nil when it succeeds or fails otherwise.
    private func skipReason(_ body: () async throws -> Void) async -> BatchSkipReason? {
        do {
            try await body()
            return nil
        } catch let skip as BatchSkip {
            return skip.reason
        } catch {
            return nil
        }
    }

    /// Hardware video encoders are missing on virtual CI runners, where the writer never
    /// becomes ready and the test would hang forever, so it only runs on a real Mac.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil, "needs a hardware video encoder"))
    func videoBecomesHEVCWithSameDuration() async throws {
        let tree = try TempTree("media")
        defer { tree.remove() }
        let input = tree.url("clip.mov")
        try await writeVideo(to: input)
        let originalBytes = try Data(contentsOf: input)
        let output = tree.url("clip-out.mov")

        try await MediaFileOptimiser().optimise(input: input, output: output, options: .standard)

        let outputAsset = AVURLAsset(url: output)
        let track = try #require(try await outputAsset.loadTracks(withMediaType: .video).first)
        let format = try #require(try await track.load(.formatDescriptions).first)
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC)
        let inputSeconds = try await AVURLAsset(url: input).load(.duration).seconds
        let outputSeconds = try await outputAsset.load(.duration).seconds
        #expect(abs(inputSeconds - outputSeconds) <= 0.1)
        #expect(try Data(contentsOf: input) == originalBytes)

        let reason = await skipReason {
            try await MediaFileOptimiser().optimise(input: output, output: tree.url("again.mov"), options: .standard)
        }
        #expect(reason == .alreadyEfficient)
    }

    @Test func wavNeedsAllowFormatChange() async throws {
        let tree = try TempTree("media")
        defer { tree.remove() }
        let input = tree.url("tone.wav")
        try writeTone(to: input)

        let reason = await skipReason {
            try await MediaFileOptimiser().optimise(input: input, output: tree.url("tone-out.wav"), options: .standard)
        }
        #expect(reason == .needsFormatChange)
    }

    @Test func wavBecomesAppleLosslessWhenAllowed() async throws {
        let tree = try TempTree("media")
        defer { tree.remove() }
        let input = tree.url("tone.wav")
        try writeTone(to: input)
        let options = BatchOptions(allowFormatChange: true)
        let optimiser = MediaFileOptimiser()

        #expect(optimiser.outputExtension(for: input, options: .standard) == "wav")
        #expect(optimiser.outputExtension(for: input, options: options) == "m4a")

        let output = tree.url("tone-out.m4a")
        try await optimiser.optimise(input: input, output: output, options: options)

        let result = try AVAudioFile(forReading: output)
        #expect(result.length == 44_100)
        let formatID = (result.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value
        #expect(formatID == kAudioFormatAppleLossless)
    }

    @Test func nonMediaFileIsUnsupported() async throws {
        let tree = try TempTree("media")
        defer { tree.remove() }
        let notes = try tree.text("notes.txt", "plain text")
        let reason = await skipReason {
            try await MediaFileOptimiser().optimise(input: notes, output: tree.url("notes-out.txt"), options: .standard)
        }
        #expect(reason == .unsupported)
    }
}
