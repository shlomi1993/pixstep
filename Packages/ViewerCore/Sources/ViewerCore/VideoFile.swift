import AVFoundation

/// What the viewer needs to know about a video before it plays.
public struct VideoInfo: Hashable, Sendable {
    public let duration: TimeInterval
    public let hasSound: Bool

    public init(duration: TimeInterval, hasSound: Bool) {
        self.duration = duration
        self.hasSound = hasSound
    }

    /// "0:07", "12:34" or "1:02:03".
    public static func text(for seconds: TimeInterval) -> String {
        let whole = seconds.isFinite ? max(0, Int(seconds)) : 0
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// Reads video files with AVFoundation. Every call blocks until the file is read, so call from a background queue.
public enum VideoFile {
    /// The size of the black picture that stands in for a video with sound only.
    private static let soundOnlySize = CGSize(width: 640, height: 360)

    /// The first frame, to show until the video plays.
    public static func firstFrame(_ url: URL, maxPixel: Int) throws -> DecodedImage {
        try ImageDecoder.checkFile(url)
        do {
            return try wait {
                let asset = AVURLAsset(url: url)
                let (isPlayable, duration) = try await asset.load(.isPlayable, .duration)
                let sound = try await asset.loadTracks(withMediaType: .audio)
                guard isPlayable, duration.seconds.isFinite, duration.seconds > 0 else { throw DecodeError.unreadable }
                let info = VideoInfo(duration: duration.seconds, hasSound: !sound.isEmpty)
                let type = SupportedTypes.identifier(forExtension: url.pathExtension) ?? AVFileType.mov.rawValue
                guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                    guard info.hasSound, let black = black(soundOnlySize) else { throw DecodeError.unreadable }
                    return DecodedImage(cgImage: black, pixelSize: soundOnlySize, typeIdentifier: type, video: info)
                }
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
                generator.requestedTimeToleranceBefore = .zero
                // Some videos start a moment after zero.
                generator.requestedTimeToleranceAfter = .positiveInfinity
                let frame = try await generator.image(at: .zero).image
                return DecodedImage(cgImage: frame, pixelSize: try await uprightSize(track), typeIdentifier: type, video: info)
            }
        } catch { throw DecodeError.unreadable }
    }

    /// Phones store portrait videos lying on their side, with a note to turn them.
    private static func uprightSize(_ track: AVAssetTrack) async throws -> CGSize {
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let turned = size.applying(transform)
        return CGSize(width: abs(turned.width).rounded(), height: abs(turned.height).rounded())
    }

    private static func black(_ size: CGSize) -> CGImage? {
        CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)?.makeImage()
    }

    // MARK: Details

    static func dateTaken(of url: URL) -> Date? {
        try? wait { await dateTaken(AVURLAsset(url: url)) }
    }

    private static func dateTaken(_ asset: AVAsset) async -> Date? {
        guard let entry = try? await asset.load(.creationDate), let date = try? await entry.load(.dateValue) else { return nil }
        // A camera without a clock writes zero, which is 1904 in these files.
        return date.timeIntervalSince1970 > 0 ? date : nil
    }

    static func metadata(of url: URL, dates: DateFormatter) -> [ImageMetadata.Section] {
        let formatDate = Locked(dates)
        return
            (try? wait {
                typealias Row = ImageMetadata.Row
                let asset = AVURLAsset(url: url)
                var video: [Row] = []
                if let track = try await asset.loadTracks(withMediaType: .video).first {
                    let size = try await uprightSize(track)
                    let (rate, bits, formats) = try await track.load(.nominalFrameRate, .estimatedDataRate, .formatDescriptions)
                    video.append(Row(label: "Dimensions", value: "\(Int(size.width)) × \(Int(size.height))"))
                    if rate > 0 { video.append(Row(label: "Frame rate", value: String(format: "%g fps", (Double(rate) * 100).rounded() / 100))) }
                    if let format = formats.first { video.append(Row(label: "Codec", value: codecName(format))) }
                    if bits > 0 { video.append(Row(label: "Data rate", value: dataRate(bits))) }
                }
                if let duration = try? await asset.load(.duration), duration.seconds.isFinite {
                    video.insert(Row(label: "Duration", value: VideoInfo.text(for: duration.seconds)), at: 0)
                }
                if let format = try await asset.loadTracks(withMediaType: .audio).first?.load(.formatDescriptions).first {
                    let channels = format.audioStreamBasicDescription?.mChannelsPerFrame ?? 0
                    let layout = channels == 1 ? ", mono" : channels == 2 ? ", stereo" : channels > 2 ? ", \(channels) channels" : ""
                    video.append(Row(label: "Sound", value: codecName(format) + layout))
                }
                var camera: [Row] = []
                if let taken = await dateTaken(asset) { camera.append(Row(label: "Date taken", value: formatDate.withLock { $0.string(from: taken) })) }
                let common = (try? await asset.load(.commonMetadata)) ?? []
                func text(_ key: AVMetadataIdentifier) async -> String? {
                    let found = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: key).first
                    return try? await found?.load(.stringValue)
                }
                let names = [await text(.commonIdentifierMake), await text(.commonIdentifierModel)].compactMap { $0 }
                if !names.isEmpty { camera.append(Row(label: "Camera", value: names.joined(separator: " "))) }
                var place: [Row] = []
                if let location = await text(.commonIdentifierLocation).flatMap(coordinates) { place.append(Row(label: "Coordinates", value: location)) }
                return [
                    ImageMetadata.Section(title: "Video", rows: video), ImageMetadata.Section(title: "Camera", rows: camera),
                    ImageMetadata.Section(title: "Location", rows: place),
                ]
            }) ?? []
    }

    /// "+32.0853+034.7818+010.000/" becomes "32.08530° N, 34.78180° E".
    static func coordinates(_ text: String) -> String? {
        var numbers: [Double] = []
        var digits = ""
        for character in text + "+" {
            if "+-/".contains(character) {
                if let number = Double(digits) { numbers.append(number) }
                digits = ""
            }
            if character != "/" { digits.append(character) }
        }
        guard numbers.count >= 2, abs(numbers[0]) <= 90, abs(numbers[1]) <= 180 else { return nil }
        return String(
            format: "%.5f° %@, %.5f° %@", abs(numbers[0]), numbers[0] < 0 ? "S" : "N", abs(numbers[1]), numbers[1] < 0 ? "W" : "E")
    }

    static func dataRate(_ bitsPerSecond: Float) -> String {
        bitsPerSecond < 1_000_000 ? "\(Int((bitsPerSecond / 1000).rounded(.up))) kbit/s" : String(format: "%.1f Mbit/s", bitsPerSecond / 1_000_000)
    }

    private static func codecName(_ format: CMFormatDescription) -> String {
        let code = format.mediaSubType.rawValue
        switch format.mediaSubType {
        case .h264: return "H.264"
        case .hevc, .hevcWithAlpha: return "HEVC"
        case .mpeg4Video: return "MPEG-4"
        case .mpeg2Video: return "MPEG-2"
        case .jpeg: return "Motion JPEG"
        case .proRes422, .proRes422HQ, .proRes422LT, .proRes422Proxy, .proRes4444, .proRes4444XQ: return "ProRes"
        case .mpeg4AAC, .mpeg4AAC_HE, .mpeg4AAC_LD: return "AAC"
        case .linearPCM: return "PCM"
        case .mpegLayer3: return "MP3"
        case .ac3, .enhancedAC3: return "Dolby Digital"
        default:
            // The four letters that name the format in the file, such as "av01".
            let letters = [24, 16, 8, 0].compactMap { UnicodeScalar(UInt8(truncatingIfNeeded: code >> UInt32($0))) }.map(Character.init)
            return String(letters).trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: Waiting

    /// AVFoundation only reads asynchronously, and the loader works with queues whose order and width it controls.
    private static func wait<T>(for work: @escaping @Sendable () async throws -> T) throws -> T {
        let result = Locked<Result<T, Error>?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            let outcome: Result<T, Error>
            do { outcome = .success(try await work()) } catch { outcome = .failure(error) }
            result.withLock { $0 = outcome }
            done.signal()
        }
        done.wait()
        return try result.withLock { $0! }.get()
    }
}
