import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Build real files in an isolated temporary directory. They go through normal
/// hashing, Vision, timeline matching and thumbnail generation. Review is simulated.
struct SampleLibrary {
    let root: URL

    static func create() async throws -> SampleLibrary {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("SecondTake-Sample-" + UUID().uuidString, isDirectory: true)
        let sample = SampleLibrary(root: directory)
        try LocalStorage.create(directory)
        do {
            try sample.pictures()
            try await sample.clips()
            return sample
        } catch {
            sample.discard()
            throw error
        }
    }

    func discard() {
        guard root.lastPathComponent.hasPrefix("SecondTake-Sample-"),
            root.deletingLastPathComponent().standardizedFileURL.path
                == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        else { return }
        try? FileManager.default.removeItem(at: root)
    }

    private func pictures() throws {
        // Command-line tests run from the package root. Embedding a Swift
        // source path here would disclose the build machine's home directory.
        let sourceURL: URL
        if let bundled = Bundle.main.url(forResource: "Summer", withExtension: "png") {
            sourceURL = bundled
        } else if Bundle.main.bundleURL.pathExtension != "app" {
            sourceURL = URL.currentDirectory().appending(path: "Resources/Summer.png")
        } else {
            throw AppIssue("The sample photos are missing from the app.")
        }
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
            let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw AppIssue("Can’t open the sample photos.") }
        let w = sheet.width / 3
        let h = sheet.height / 3
        let names = [
            "Alpine Lake", "Winston", "Winston at the beach", "Last Light", "The Cabin", "Coffee Break",
            "Sailing", "Wildflowers", "Hillside",
        ]
        let days = [24, 22, 22, 21, 20, 18, 17, 16, 15]
        let albums = ["Camera", "Downloads", "Messages", "Snapchat"]
        for folder in albums { try LocalStorage.create(root.appendingPathComponent(folder)) }
        let memoryID = "1437efae-1331-4a93-befd-8b52427c9e8a"
        let memory = ["Memory ID": memoryID, "Media Type": "Image", "Date": "2022-02-20 17:32:12 UTC"]
        try JSONSerialization.data(withJSONObject: ["Saved Media": [memory]])
            .write(to: root.appendingPathComponent("Snapchat/memories_history.json"))
        for (index, name) in names.enumerated() {
            try Task.checkCancellation()
            let rect = CGRect(x: index % 3 * w + 4, y: index / 3 * h + 4, width: w - 8, height: h - 8)
            guard let photo = sheet.cropping(to: rect) else { throw AppIssue("Couldn’t create a sample image.") }
            let date = "2024:07:\(days[index]) 16:32:\(index == 2 ? "15" : "12")"
            let original = root.appendingPathComponent("Camera/\(name).jpg")
            try Self.jpeg(photo, to: original, date: date)
            if [0, 3, 4, 5, 8].contains(index) {
                let destination =
                    switch index {
                    case 5: "Snapchat/2022-02-20_\(memoryID)-main.jpg"
                    case 8: "Downloads/2021-09-11_Hillside.jpg"
                    default: "Downloads/\(name) copy.jpg"
                    }
                try FileManager.default.copyItem(at: original, to: root.appendingPathComponent(destination))
            }
            if index == 4 {
                try FileManager.default.copyItem(
                    at: original, to: root.appendingPathComponent("Messages/Cabin weekend.jpg"))
            }
            if [0, 4, 6].contains(index) {
                let day = "2025:08:\(days[index]) 12:01:00"
                let small = try Self.resize(photo, size: 250)
                try Self.jpeg(
                    small, to: root.appendingPathComponent("Messages/\(name) from chat.jpg"), quality: 0.56, date: day)
            }
            if index == 7 {
                let input = CIImage(cgImage: photo)
                let soft = input.clampedToExtent().applyingFilter(
                    "CIGaussianBlur", parameters: [kCIInputRadiusKey: 11.0])
                if let blurred = CIContext().createCGImage(soft, from: input.extent) {
                    try Self.jpeg(blurred, to: root.appendingPathComponent("Camera/Out of focus.jpg"), date: date)
                }
            }
        }
        guard let context = Self.context(320, 320) else { throw AppIssue("Can’t draw a sample.") }
        context.setFillColor(CGColor(gray: 0.02, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 320))
        if let black = context.makeImage() {
            try Self.jpeg(black, to: root.appendingPathComponent("Camera/Pocket.jpg"))
        }
        if let small = try? Self.resize(sheet, size: 720) {
            try Self.jpeg(
                small, to: root.appendingPathComponent("Downloads/Screenshot 2024-07-25.jpg"),
                date: "2024:07:25 15:11:29")
            if let crop = small.cropping(to: CGRect(x: 0, y: 0, width: 480, height: 720)) {
                try Self.jpeg(
                    crop, to: root.appendingPathComponent("Downloads/Screenshot 2024-07-26.jpg"),
                    date: "2024:07:26 10:15:32")
            }
        }
    }

    static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func resize(_ image: CGImage, size: Int) throws -> CGImage {
        guard let c = context(size, size) else { throw AppIssue("Couldn’t draw a sample image.") }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let image = c.makeImage() else { throw AppIssue("Couldn’t resize a sample image.") }
        return image
    }

    static func jpeg(_ image: CGImage, to url: URL, quality: Double = 0.97, date: String? = nil) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw AppIssue("Unable to write sample photo.") }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let date { props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: date] }
        CGImageDestinationAddImage(destination, image, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw AppIssue("Unable to finish writing sample photo.") }
    }

    private func clips() async throws {
        let movie = root.appendingPathComponent("Camera/Evening sail.mp4")
        try await SampleClip.write(to: movie, range: 0..<8)
        try FileManager.default.copyItem(at: movie, to: root.appendingPathComponent("Downloads/Evening sail copy.mp4"))
        try await SampleClip.write(to: root.appendingPathComponent("Messages/At sea.mp4"), range: 2..<6)
    }
}
