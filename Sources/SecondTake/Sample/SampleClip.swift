import AVFoundation
import CoreGraphics
import Foundation

enum SampleClip {
    static let width = 480, height = 320
    static let fps = 15
    static func write(to url: URL, range: Range<Int>) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attr: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attr)
        guard writer.canAdd(input) else { throw AppIssue("Can’t encode the sample video.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? AppIssue("Can’t start the sample video.") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adapter.pixelBufferPool else { throw AppIssue("Can’t allocate video frames.") }
        do {
            for frame in 0..<(range.count * fps) {
                try Task.checkCancellation()
                let deadline = Date.now.addingTimeInterval(10)
                while !input.isReadyForMoreMediaData {
                    if writer.status != .writing || Date.now > deadline {
                        throw writer.error ?? AppIssue("Video encoder timed out.")
                    }
                    try await Task.sleep(for: .milliseconds(5))
                }
                let time = Double(range.lowerBound) + Double(frame) / Double(fps)
                try autoreleasepool {
                    var pixelBuffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
                        let buffer = pixelBuffer
                    else { throw AppIssue("Can’t draw the next frame.") }
                    try draw(buffer, time: time)
                    guard
                        adapter.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: Int32(fps)))
                    else { throw writer.error ?? AppIssue("Can’t write the next frame.") }
                }
            }
            input.markAsFinished()
            await writer.finishWriting()
            if writer.status != .completed { throw writer.error ?? AppIssue("Can’t finish the sample clip.") }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
    }

    private static func draw(_ buffer: CVPixelBuffer, time: Double) throws {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let space = CGColorSpaceCreateDeviceRGB()
        guard
            let c = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw AppIssue("Can’t open the drawing context.") }
        func color(_ hex: Int) -> CGColor {
            CGColor(
                red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let sky = [color(0x4969b2), color(0xea8996), color(0xffc17e)] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: sky, locations: [0, 0.64, 1]) {
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 320), end: CGPoint(x: 0, y: 108), options: [])
        }
        c.setFillColor(color(0xfff1bc))
        c.fillEllipse(in: CGRect(x: 312, y: 148 - time * 3, width: 68, height: 68))
        func ridge(_ base: Double, _ amplitude: Double, _ speed: Double, _ hex: Int) {
            c.setFillColor(color(hex))
            c.beginPath()
            c.move(to: .zero)
            for x in stride(from: 0, through: width, by: 3) {
                let t = Double(x) * 0.024 + time * speed
                let y = base + amplitude * (sin(t) + 0.4 * cos(t * 2.7))
                c.addLine(to: CGPoint(x: Double(x), y: y))
            }
            c.addLine(to: CGPoint(x: width, y: 0))
            c.closePath()
            c.fillPath()
        }
        ridge(130, 22, 0.04, 0xab6689)
        ridge(116, 12, 0.06, 0x574e83)
        ridge(105, 2, 0.75, 0x43639d)
        ridge(86, 4, 1.4, 0x344783)
        c.saveGState()
        c.translateBy(x: 48 + time * 48, y: 68 + sin(time * 3) * 3)
        c.rotate(by: 0.045 * sin(time * 3))
        func polygon(_ points: [CGPoint], _ hex: Int) {
            c.setFillColor(color(hex))
            c.addLines(between: points)
            c.closePath()
            c.fillPath()
        }
        polygon([.init(x: -38, y: 13), .init(x: 45, y: 13), .init(x: 26, y: -2), .init(x: -29, y: -2)], 0x191e42)
        polygon([.init(x: 0, y: 19), .init(x: 0, y: 111), .init(x: 38, y: 19)], 0xffedd6)
        polygon([.init(x: -4, y: 19), .init(x: -4, y: 87), .init(x: -33, y: 19)], 0xff8164)
        c.restoreGState()
        ridge(59, 5, 1.8, 0x252e63)
        ridge(31, 6, 2.1, 0x1d234c)
    }
}
