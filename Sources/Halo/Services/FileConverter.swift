import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Quick conversions for files on the Shelf. Results are saved next to the original
/// (or on the Desktop when that folder is read-only).
enum FileConverter {
    enum Action: Hashable {
        case image(UTType)
        case halfSize
        case video720
        case videoHEVC
        case extractAudio
        case zip

        var title: String {
            switch self {
            case .image(let type): return "Convert to \(type.preferredFilenameExtension?.uppercased() ?? "image")"
            case .halfSize: return "Resize to 50%"
            case .video720: return "Compress video (720p MP4)"
            case .videoHEVC: return "Compress video (1080p HEVC)"
            case .extractAudio: return "Extract audio (M4A)"
            case .zip: return "Compress to ZIP"
            }
        }

        var symbol: String {
            switch self {
            case .image: return "photo"
            case .halfSize: return "arrow.down.right.and.arrow.up.left"
            case .video720, .videoHEVC: return "film"
            case .extractAudio: return "waveform"
            case .zip: return "doc.zipper"
            }
        }
    }

    enum Failure: Error { case unreadable, unwritable, exportFailed }

    static func actions(for url: URL) -> [Action] {
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        var list: [Action] = []
        if type.conforms(to: .image) {
            let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
            list += [UTType.jpeg, .png, .heic, .webP, .tiff]
                .filter { writable.contains($0.identifier) && !type.conforms(to: $0) }
                .map { .image($0) }
            list.append(.halfSize)
        }
        if type.conforms(to: .movie) || type.conforms(to: .video) {
            list += [.video720, .videoHEVC, .extractAudio]
        } else if type.conforms(to: .audio) {
            list.append(.extractAudio)
        }
        list.append(.zip)
        return list
    }

    static func run(_ action: Action, on url: URL) async throws -> URL {
        switch action {
        case .image(let type):
            return try convertImage(url, to: type, halfSize: false)
        case .halfSize:
            let type = UTType(filenameExtension: url.pathExtension) ?? .png
            return try convertImage(url, to: type, halfSize: true)
        case .video720:
            return try await export(url, preset: AVAssetExportPreset1280x720, type: .mp4, ext: "mp4", suffix: " 720p")
        case .videoHEVC:
            return try await export(url, preset: AVAssetExportPresetHEVC1920x1080, type: .mov, ext: "mov", suffix: " HEVC")
        case .extractAudio:
            return try await export(url, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", suffix: "")
        case .zip:
            return try await zip(url)
        }
    }

    private static func convertImage(_ url: URL, to type: UTType, halfSize: Bool) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure.unreadable }
        let image: CGImage?
        if halfSize {
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let w = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 2000
            let h = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 2000
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h) / 2,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image else { throw Failure.unreadable }
        let out = outputURL(for: url, suffix: halfSize ? " (50%)" : "", ext: type.preferredFilenameExtension ?? "img")
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else {
            throw Failure.unwritable
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.unwritable }
        return out
    }

    private static func export(_ url: URL, preset: String, type: AVFileType, ext: String, suffix: String) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.exportFailed }
        let out = outputURL(for: url, suffix: suffix, ext: ext)
        try await session.export(to: out, as: type)
        return out
    }

    private static func zip(_ url: URL) async throws -> URL {
        let out = outputURL(for: url, suffix: "", ext: "zip")
        return try await withCheckedThrowingContinuation { continuation in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            task.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, out.path]
            task.terminationHandler = { p in
                if p.terminationStatus == 0 { continuation.resume(returning: out) } else { continuation.resume(throwing: Failure.exportFailed) }
            }
            do { try task.run() } catch { continuation.resume(throwing: error) }
        }
    }

    private static func outputURL(for url: URL, suffix: String, ext: String) -> URL {
        var folder = url.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: folder.path) {
            folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        }
        let base = url.deletingPathExtension().lastPathComponent + suffix
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}
