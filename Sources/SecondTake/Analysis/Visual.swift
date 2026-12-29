import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Vision

enum Visual {
    static func thumbnail(_ source: CGImageSource, size: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw AppIssue("Couldn’t decode a preview.") }
        return image
    }

    /// Work on a canonical color space so profile and orientation tags don't control similarity.
    static func pixels(_ image: CGImage, size: Int) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: size * size * 4)
        try buffer.withUnsafeMutableBytes { bytes in
            guard let color = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: bytes.baseAddress, width: size, height: size,
                    bitsPerComponent: 8, bytesPerRow: size * 4, space: color,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { throw AppIssue("Couldn’t create a preview buffer.") }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        return buffer
    }

    static func frame(_ image: CGImage, at time: Double = 0, still: Bool = true) throws -> Frame {
        let pixels = try pixels(image, size: 8)
        var rgb = Data(capacity: 192)
        var gray = [Int](repeating: 0, count: 64)
        for i in gray.indices {
            let j = i * 4
            rgb.append(contentsOf: pixels[j..<j + 3])
            gray[i] = (Int(pixels[j]) * 54 + Int(pixels[j + 1]) * 183 + Int(pixels[j + 2]) * 19) >> 8
        }
        let mean = gray.reduce(0, +) / 64
        var light: UInt64 = 0
        var edges: UInt64 = 0
        var variance: Float = 0
        for i in gray.indices {
            let next = i % 8 == 7 ? (i + 8) % 64 : i + 1
            if gray[i] > mean { light |= 1 << i }
            if gray[i] > gray[next] + 1 { edges |= 1 << i }
            variance += Float((gray[i] - mean) * (gray[i] - mean))
        }
        return Frame(
            time: time, edges: edges, light: light, rgb: rgb, contrast: sqrt(variance / 64) / 255,
            brightness: Float(mean) / 255, detail: still ? try detail(image) : 0)
    }

    /// Laplacian energy on a fixed scale. Flagging a soft frame is a suggestion, never a deletion rule.
    private static func detail(_ image: CGImage) throws -> Float {
        let n = 192
        let bytes = try pixels(image, size: n)
        var gray = [Int](repeating: 0, count: n * n)
        for i in gray.indices { gray[i] = (Int(bytes[i * 4]) + 2 * Int(bytes[i * 4 + 1]) + Int(bytes[i * 4 + 2])) >> 2 }
        var sum = 0
        for y in 1..<n - 1 {
            for x in 1..<n - 1 {
                let i = y * n + x
                sum += abs(4 * gray[i] - gray[i - 1] - gray[i + 1] - gray[i - n] - gray[i + n])
            }
        }
        return Float(sum) / Float(255 * (n - 2) * (n - 2))
    }

    /// An 8×8 average can hide a changed expression, a timestamp or a
    /// small object. Compare local edge patterns before calling two shots
    /// versions of one picture. Flat patches contribute little to this test.
    static func localEdges(_ image: CGImage) throws -> Data {
        let n = 32
        let rgba = try pixels(image, size: n)
        var luma = [Int](repeating: 0, count: n * n)
        for i in luma.indices {
            luma[i] = (Int(rgba[i * 4]) + 2 * Int(rgba[i * 4 + 1]) + Int(rgba[i * 4 + 2])) / 4
        }
        var signature = Data(repeating: 128, count: n * n)
        for y in 1..<(n - 1) {
            for x in 1..<(n - 1) {
                let i = y * n + x
                let energy = 4 * luma[i] - luma[i - 1] - luma[i + 1] - luma[i - n] - luma[i + n]
                signature[i] = UInt8(clamping: 128 + energy / 3)
            }
        }
        return signature
    }

    static func consistentDetail(_ a: Analysis, _ b: Analysis) -> Bool {
        guard a.faceCount == b.faceCount else { return false }
        guard let lhs = a.localEdges, let rhs = b.localEdges else { return true }
        guard lhs.count == 1024, rhs.count == 1024 else { return false }
        var total = 0
        for y in stride(from: 0, to: 32, by: 4) {
            for x in stride(from: 0, to: 32, by: 4) {
                var patch = 0
                for j in y..<(y + 4) {
                    for i in (32 * j + x)..<(32 * j + x + 4) { patch += abs(Int(lhs[i]) - Int(rhs[i])) }
                }
                if patch > 16 * 26 { return false }
                total += patch
            }
        }
        return total <= 1024 * 8
    }

    static func analyze(_ image: CGImage) throws -> Analysis {
        var result = Analysis(frames: [try frame(image)], localEdges: try localEdges(image))
        let printRequest = VNGenerateImageFeaturePrintRequest()
        printRequest.revision = VNGenerateImageFeaturePrintRequestRevision2
        printRequest.imageCropAndScaleOption = .scaleFit
        let faces = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        // Face quality is a relative aid for choosing a burst frame. No face identities or crops are stored.
        if (try? handler.perform([faces])) != nil, let observations = faces.results {
            result.faceCount = observations.count
            result.faceQuality = observations.compactMap { $0.faceCaptureQuality }.min()
        }
        if (try? handler.perform([printRequest])) != nil,
            let observation = printRequest.results?.first, observation.elementType == .float
        {
            result.feature = observation.data
        }
        return result
    }

    /// Revision 2 prints are unit-length Float32 vectors. Use aligned storage for vector math.
    static func distance(_ a: Data?, _ b: Data?) -> Float? {
        guard let a, let b, a.count == b.count, a.count >= 4, a.count % 4 == 0 else { return nil }
        return a.withUnsafeBytes { lhs in
            b.withUnsafeBytes { rhs -> Float? in
                guard let x = lhs.baseAddress, let y = rhs.baseAddress else { return nil }
                var distance: Float = 0
                if Int(bitPattern: x) % 4 == 0 && Int(bitPattern: y) % 4 == 0 {
                    vDSP_distancesq(
                        x.assumingMemoryBound(to: Float.self), 1, y.assumingMemoryBound(to: Float.self),
                        1, &distance, vDSP_Length(a.count / 4))
                } else {
                    for i in stride(from: 0, to: a.count, by: 4) {
                        let delta =
                            lhs.loadUnaligned(fromByteOffset: i, as: Float.self)
                            - rhs.loadUnaligned(fromByteOffset: i, as: Float.self)
                        distance += delta * delta
                    }
                }
                return distance.isFinite ? sqrt(distance) : nil
            }
        }
    }
}

extension Frame {
    func difference(_ other: Frame) -> (hash: Int, color: Float) {
        let bits = (edges ^ other.edges).nonzeroBitCount + (light ^ other.light).nonzeroBitCount
        guard rgb.count == 192 && other.rgb.count == rgb.count else { return (128, 1) }
        let delta = rgb.withUnsafeBytes { (a: UnsafeRawBufferPointer) -> Int in
            other.rgb.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Int in
                var total = 0
                for i in 0..<192 { total += abs(Int(a[i]) - Int(b[i])) }
                return total
            }
        }
        return (bits, Float(delta) / (255 * 192))
    }
}
