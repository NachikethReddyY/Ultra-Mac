import AVFoundation
import CoreMedia
import Foundation

/// Video to HEVC with AVFoundation, and opt-in WAV/AIFF to Apple Lossless (`.m4a`).
public struct MediaFileOptimiser: FileOptimiser {
    public let id = "batch-media"
    public let categories: Set<FileCategory> = [.video, .audio]
    public var isAvailable: Bool { true }

    public init() {}

    private static let losslessSources: Set<String> = ["wav", "wave", "aif", "aiff"]

    public func outputExtension(for input: URL, options: BatchOptions) -> String {
        let ext = input.pathExtension.lowercased()
        guard options.allowFormatChange, Self.losslessSources.contains(ext) else { return input.pathExtension }
        return "m4a"
    }

    public func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        switch FileCategory(pathExtension: input.pathExtension) {
        case .video:
            try await transcodeVideo(input: input, output: output, options: options)
        case .audio:
            try convertAudio(input: input, output: output, options: options)
        default:
            throw BatchSkip(.unsupported)
        }
    }

    public func estimate(input: URL, options: BatchOptions) async throws -> Int64 {
        guard FileCategory(pathExtension: input.pathExtension) == .video else {
            return try await BatchEstimate.byRunning(self, input: input, options: options)
        }
        let (session, _) = try await exportSession(for: input, options: options)
        return try await session.estimatedOutputFileLengthInBytes
    }

    // MARK: Video

    private func exportSession(for input: URL, options: BatchOptions) async throws -> (AVAssetExportSession, AVFileType) {
        let asset = AVURLAsset(url: input)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw BatchSkip(.unsupported)
        }
        guard let format = try await track.load(.formatDescriptions).first else {
            throw BatchSkip(.unsupported)
        }
        let codec = CMFormatDescriptionGetMediaSubType(format)
        if codec == kCMVideoCodecType_HEVC || codec == kCMVideoCodecType_HEVCWithAlpha {
            throw BatchSkip(.alreadyEfficient)
        }
        if Self.isProRes(codec) {
            throw BatchSkip(.editingFormat)
        }

        let preset = options.quality == .smaller ? AVAssetExportPresetHEVC1920x1080 : AVAssetExportPresetHEVCHighestQuality
        let fileType: AVFileType
        switch input.pathExtension.lowercased() {
        case "mp4": fileType = .mp4
        case "m4v": fileType = .m4v
        default: fileType = .mov
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: fileType)
        else {
            throw BatchSkip(.unsupported)
        }
        session.metadata = try await asset.load(.metadata)
        session.shouldOptimizeForNetworkUse = fileType == .mp4 || fileType == .m4v
        return (session, fileType)
    }

    private func transcodeVideo(input: URL, output: URL, options: BatchOptions) async throws {
        let (session, fileType) = try await exportSession(for: input, options: options)
        try await session.export(to: output, as: fileType)

        let inputSeconds = try await AVURLAsset(url: input).load(.duration).seconds
        let outputSeconds = try await AVURLAsset(url: output).load(.duration).seconds
        guard abs(inputSeconds - outputSeconds) <= 0.1 else {
            try? FileManager.default.removeItem(at: output)
            throw EngineError("Converted video duration does not match the original")
        }
    }

    /// ProRes FourCCs start with `ap4` (4444 family) or `apc` (422 family).
    private static func isProRes(_ codec: CMVideoCodecType) -> Bool {
        let bytes = withUnsafeBytes(of: codec.bigEndian) { Array($0) }
        let fourCC = String(decoding: bytes, as: UTF8.self)
        return fourCC.hasPrefix("ap4") || fourCC.hasPrefix("apc")
    }

    // MARK: Audio

    private func convertAudio(input: URL, output: URL, options: BatchOptions) throws {
        guard Self.losslessSources.contains(input.pathExtension.lowercased()) else {
            throw BatchSkip(.alreadyEfficient)
        }
        guard options.allowFormatChange else { throw BatchSkip(.needsFormatChange) }

        let reader = try AVAudioFile(forReading: input)
        let format = reader.processingFormat
        let inputLength = reader.length
        let bitDepth = reader.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int ?? 16
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitDepthHintKey: bitDepth,
        ]
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else {
            throw EngineError("Could not allocate an audio buffer")
        }
        do {
            let writer = try AVAudioFile(forWriting: output, settings: settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            var remaining = inputLength
            while remaining > 0 {
                try Task.checkCancellation()
                try reader.read(into: buffer, frameCount: AVAudioFrameCount(min(remaining, 32_768)))
                if buffer.frameLength == 0 { break }
                try writer.write(from: buffer)
                remaining -= AVAudioFramePosition(buffer.frameLength)
            }
            writer.close()
        }

        let verified = try AVAudioFile(forReading: output)
        guard verified.length == inputLength else {
            try? FileManager.default.removeItem(at: output)
            throw EngineError("Converted audio length does not match the original")
        }
    }
}
