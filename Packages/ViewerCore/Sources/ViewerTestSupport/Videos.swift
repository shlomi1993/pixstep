import AVFoundation

extension Fixtures {
    /// Records a video: the four colored corners, with a white bar that moves from left to right.
    /// - Parameters:
    ///   - picture: Leave out for a file that has sound only.
    ///   - sound: Adds a silent sound track, so that tests stay quiet.
    ///   - quarterTurns: Stored as a note to turn the picture, like phones do.
    @discardableResult
    public func video(
        _ name: String, seconds: Double = 1, width: Int = 320, height: Int = 180, framesPerSecond: Int = 30, picture: Bool = true, sound: Bool = false,
        quarterTurns: Int = 0, taken: String? = nil
    ) -> URL {
        let url = url(name)
        let writer = try! AVAssetWriter(outputURL: url, fileType: url.pathExtension == "mov" ? .mov : .mp4)
        if let taken {
            writer.metadata = [
                (AVMetadataIdentifier.quickTimeMetadataCreationDate, taken), (.quickTimeMetadataMake, "Apple"), (.quickTimeMetadataModel, "iPhone 15"),
                (.quickTimeMetadataLocationISO6709, "+32.0853+034.7818+010.000/"),
            ].map { identifier, value in
                let item = AVMutableMetadataItem()
                item.identifier = identifier
                item.dataType = "com.apple.metadata.datatype.UTF-8"
                item.value = value as NSString
                return item
            }
        }
        var tracks: [(input: AVAssetWriterInput, count: Int, append: (Int) -> Bool)] = []
        if picture {
            let input = AVAssetWriterInput(
                mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
            input.transform = CGAffineTransform(rotationAngle: CGFloat(quarterTurns) * .pi / 2)
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            let corners = Self.corners(width: width, height: height)
            let count = max(1, Int(seconds * Double(framesPerSecond)))
            tracks.append(
                (
                    input, count,
                    { frame in
                        let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(framesPerSecond))
                        return adaptor.append(Self.frame(corners, bar: Double(frame) / Double(count)), withPresentationTime: time)
                    }
                ))
        }
        if sound {
            let rate = 44_100
            let input = AVAssetWriterInput(
                mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2])
            // One buffer per tenth of a second.
            tracks.append((input, Int(seconds * 10), { input.append(Self.silence(frames: rate / 10, rate: rate, index: $0)) }))
        }
        tracks.forEach { writer.add($0.input) }
        precondition(writer.startWriting(), "could not write \(name): \(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        var written = tracks.map { _ in 0 }
        while written != tracks.map(\.count) {
            // Whichever track the writer asks for, so that sound and picture stay close together in the file.
            guard let ready = tracks.indices.first(where: { written[$0] < tracks[$0].count && tracks[$0].input.isReadyForMoreMediaData }) else {
                usleep(1000)
                continue
            }
            precondition(tracks[ready].append(written[ready]), "could not write \(name): \(String(describing: writer.error))")
            written[ready] += 1
            if written[ready] == tracks[ready].count { tracks[ready].input.markAsFinished() }
        }
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        precondition(writer.status == .completed, "could not write \(name): \(String(describing: writer.error))")
        return url
    }

    private static func frame(_ picture: CGImage, bar: Double) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let (width, height) = (picture.width, picture.height)
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let frame = buffer!
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(frame), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(frame),
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(.white)
        context.fill(CGRect(x: Double(width) * bar, y: Double(height) * 0.4, width: Double(width) * 0.05, height: Double(height) * 0.2))
        return frame
    }

    private static func silence(frames: Int, rate: Int, index: Int) -> CMSampleBuffer {
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &description)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: frames * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frames * 4,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: frames * 4)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block!, formatDescription: description!, sampleCount: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(index * frames), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &sample)
        return sample!
    }
}
