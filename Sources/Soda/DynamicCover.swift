import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// Lock-screen dynamic cover (iOS 26): a slow-push loop video
/// generated locally from the still cover, cached on disk.
/// Static artwork always stays as the fallback.
@available(iOS 26.0, *)
final class DynamicCover {
    static let shared = DynamicCover()
    private let queue = DispatchQueue(label: "soda.dynamic-cover", qos: .utility)
    private var inFlight: [String: [(URL?) -> Void]] = [:]
    private let lock = NSLock()
    private init() {}

    static var isSupported: Bool {
        let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        return keys.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork)
            || keys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork)
    }

    /// Animated artwork entries for nowPlayingInfo (1:1 + 3:4).
    /// 1080 wide: the lock screen expands the 3:4 variant across a
    /// ~1179px-wide display, so the old 720 render was upscaled
    /// ~1.6x and read as blurry (user screenshot 2026-12-24). The
    /// source cover side is part of the artwork ID: a video first
    /// rendered from a small list-size peek must not be served
    /// forever once the HD cover lands (the cached file is keyed
    /// by this ID, so a rebuilt entry previously hit the old file).
    func entries(id: String, cover: UIImage) -> [String: Any] {
        var out: [String: Any] = [:]
        let side = Int(max(cover.size.width, cover.size.height))
        for (key, suffix, w, h) in [
            (MPNowPlayingInfoProperty1x1AnimatedArtwork, "1x1", 1080, 1080),
            (MPNowPlayingInfoProperty3x4AnimatedArtwork, "3x4", 1080, 1440),
        ] where MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(key) {
            let artworkID = "\(id)-hd-v4-\(side)-\(suffix)"
            let preview = Self.cropped(cover, aspect: CGFloat(w) / CGFloat(h))
            out[key] = MPMediaItemAnimatedArtwork(
                artworkID: artworkID,
                previewImageRequestHandler: { _, completion in completion(preview) },
                videoAssetFileURLRequestHandler: { [weak self] _, completion in
                    self?.videoURL(artworkID: artworkID, cover: cover, width: w, height: h, completion: completion)
                })
        }
        return out
    }

    enum Variant {
        case square
        case tall
        var suffix: String { self == .square ? "1x1" : "3x4" }
        var aspect: CGFloat { self == .square ? 1 : 0.75 }
        var infoKey: String {
            self == .square
                ? MPNowPlayingInfoProperty1x1AnimatedArtwork
                : MPNowPlayingInfoProperty3x4AnimatedArtwork
        }
    }

    /// Real motion-cover artwork: the matched video file itself,
    /// already prepared to the variant aspect.
    func motionEntry(id: String, preview: UIImage, videoURL: URL,
                     variant: Variant) -> MPMediaItemAnimatedArtwork? {
        guard MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
                .contains(variant.infoKey),
              FileManager.default.fileExists(atPath: videoURL.path)
        else { return nil }
        return MPMediaItemAnimatedArtwork(
            artworkID: "\(id)-motion-\(variant.suffix)",
            previewImageRequestHandler: { _, completion in completion(preview) },
            videoAssetFileURLRequestHandler: { _, completion in
                completion(FileManager.default
                    .fileExists(atPath: videoURL.path) ? videoURL : nil)
            })
    }

    /// A tall 3:4 motion video is used as-is; anything else is
    /// center-cropped to 3:4 and cached, because the tall variant
    /// is the one the lock screen expands full-screen. A square
    /// file whose crop fails falls back to the 1:1 variant.
    func prepareMotionVideo(_ url: URL) async -> (variant: Variant, url: URL)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform)
        else { return nil }
        let size = natural.applying(transform)
        let width = abs(size.width)
        let height = abs(size.height)
        guard width > 0, height > 0 else { return nil }
        let aspect = width / height
        if (0.70...0.80).contains(aspect) { return (.tall, url) }
        let cropped = Self.cacheDir.appendingPathComponent(
            url.deletingPathExtension().lastPathComponent + "-3x4crop.mp4")
        if FileManager.default.fileExists(atPath: cropped.path) {
            return (.tall, cropped)
        }
        guard let duration = try? await asset.load(.duration),
              duration > .zero else {
            return (0.95...1.05).contains(aspect) ? (.square, url) : nil
        }
        if await Self.exportCropped(asset: asset, track: track,
                                    duration: duration, transform: transform,
                                    sourceSize: CGSize(width: width, height: height),
                                    to: cropped) {
            Self.prune()
            return (.tall, cropped)
        }
        return (0.95...1.05).contains(aspect) ? (.square, url) : nil
    }

    /// First frame of a motion video, for the preview shown while
    /// the video loads.
    func previewImage(forVideo url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1080, height: 1440)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5,
                                                        preferredTimescale: 600)
        return await withCheckedContinuation { continuation in
            generator.generateCGImagesAsynchronously(
                forTimes: [NSValue(time: .zero)]) { _, image, _, _, _ in
                continuation.resume(returning: image.map(UIImage.init(cgImage:)))
            }
        }
    }

    private static func exportCropped(asset: AVAsset, track: AVAssetTrack,
                                      duration: CMTime,
                                      transform: CGAffineTransform,
                                      sourceSize: CGSize,
                                      to destination: URL) async -> Bool {
        let renderSize = CGSize(width: 1080, height: 1440)
        let scale = max(renderSize.width / sourceSize.width,
                        renderSize.height / sourceSize.height)
        let translate = CGAffineTransform(
            translationX: (renderSize.width - sourceSize.width * scale) / 2,
            y: (renderSize.height - sourceSize.height * scale) / 2)
        let layerTransform = transform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(translate)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(layerTransform, at: .zero)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else { return false }
        session.videoComposition = composition
        session.outputURL = destination
        session.outputFileType = .mp4
        try? FileManager.default.removeItem(at: destination)
        return await withCheckedContinuation { continuation in
            session.exportAsynchronously {
                let ok = session.status == .completed
                    && FileManager.default.fileExists(atPath: destination.path)
                if !ok { try? FileManager.default.removeItem(at: destination) }
                continuation.resume(returning: ok)
            }
        }
    }

    static func cropped(_ image: UIImage, aspect: CGFloat) -> UIImage {
        guard let cg = image.cgImage, aspect > 0 else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let current = w / h
        guard abs(current - aspect) > 0.01 else { return image }
        let cw = current > aspect ? h * aspect : w
        let ch = current > aspect ? h : w / aspect
        let rect = CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)
        guard let cropped = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    private static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dynamic-cover", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Render both variants ahead of the system's request so its
    /// video handler answers with a finished file immediately.
    func prepare(id: String, cover: UIImage) {
        let side = Int(max(cover.size.width, cover.size.height))
        for (suffix, w, h) in [("1x1", 1080, 1080), ("3x4", 1080, 1440)] {
            videoURL(artworkID: "\(id)-hd-v4-\(side)-\(suffix)", cover: cover, width: w, height: h) { _ in }
        }
    }

    private func videoURL(artworkID: String, cover: UIImage, width: Int, height: Int,
                          completion: @escaping (URL?) -> Void) {
        let url = Self.cacheDir.appendingPathComponent("\(artworkID).mp4")
        // A tiny leftover from an interrupted render would poison
        // the cache forever: only a plausibly complete file counts.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if let size, size > 64 * 1024 { completion(url); return }
        // Rendering 180 frames of 1080x1440 while locked is heavy
        // CPU and memory work in the background and gets the
        // process killed mid-song. A missing loop is only built
        // in the foreground; locked, the still cover stands.
        guard UIApplication.shared.applicationState == .active else {
            completion(nil); return
        }
        if size != nil { try? FileManager.default.removeItem(at: url) }
        queue.async { [weak self] in
            guard let self else { completion(nil); return }
            self.lock.lock()
            if var waiters = self.inFlight[artworkID] {
                waiters.append(completion); self.inFlight[artworkID] = waiters; self.lock.unlock(); return
            }
            self.inFlight[artworkID] = [completion]; self.lock.unlock()
            // Locking the phone mid-render must stop the work:
            // two 180-frame encodes in the background are exactly
            // the heavy load that gets the process killed.
            guard UIApplication.shared.applicationState == .active else {
                self.lock.lock()
                let waiters = self.inFlight.removeValue(forKey: artworkID) ?? []
                self.lock.unlock()
                DispatchQueue.main.async { waiters.forEach { $0(nil) } }
                return
            }
            let ok = Self.render(to: url, cover: cover, width: width, height: height)
            if ok { Self.prune() }
            self.lock.lock()
            let waiters = self.inFlight.removeValue(forKey: artworkID) ?? []
            self.lock.unlock()
            let delivered: URL? = ok ? url : nil
            DispatchQueue.main.async { waiters.forEach { $0(delivered) } }
        }
    }

    private static func render(to url: URL, cover: UIImage, width: Int, height: Int) -> Bool {
        guard cover.cgImage != nil else { return false }
        // A partial file from an earlier interrupted render makes
        // AVAssetWriter fail and the ready-wait below spin forever.
        try? FileManager.default.removeItem(at: url)
        // Draw from a right-sized copy, not the full-resolution
        // cover, 180 times over.
        let cover = downscaled(cover, maxSide: CGFloat(max(width, height)))
        let fps = 30, frames = fps * 6
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 6_000_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ])
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                ])
            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: .zero)
            for frame in 0..<frames {
                if frame % 30 == 0,
                   UIApplication.shared.applicationState != .active {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    return false
                }
                // Bounded wait: a failed writer never becomes ready,
                // and an unbounded spin in the background gets the
                // app killed mid-song.
                let deadline = Date().addingTimeInterval(10)
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed || writer.status == .cancelled || Date() > deadline {
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: url)
                        return false
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }
                let progress = Double(frame) / Double(frames)
                let eased = 0.5 - 0.5 * cos(progress * 2 * .pi)
                let appended: Bool = autoreleasepool {
                    guard let buffer = pixelBuffer(pool: adaptor.pixelBufferPool,
                                                   width: width, height: height, cover: cover,
                                                   scale: CGFloat(1.0 + 0.08 * eased),
                                                   dy: CGFloat(-0.02 * eased) * CGFloat(height)) else {
                        return false
                    }
                    return adaptor.append(buffer, withPresentationTime:
                        CMTimeMultiply(CMTime(value: 1, timescale: CMTimeScale(fps)), multiplier: Int32(frame)))
                }
                if !appended {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    return false
                }
            }
            input.markAsFinished()
            let semaphore = DispatchSemaphore(value: 0)
            var ok = false
            writer.finishWriting { ok = writer.status == .completed; semaphore.signal() }
            // A stuck writer must not block the serial queue for
            // every later cover.
            if semaphore.wait(timeout: .now() + 15) == .timedOut {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: url)
                return false
            }
            if !ok { try? FileManager.default.removeItem(at: url) }
            return ok
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    private static func downscaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide, side > 0 else { return image }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func pixelBuffer(pool: CVPixelBufferPool?, width: Int, height: Int, cover: UIImage,
                                    scale: CGFloat, dy: CGFloat) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { return nil }
            return fill(buffer, width: width, height: height, cover: cover, scale: scale, dy: dy)
        }
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_32BGRA, attrs as CFDictionary,
                                  &buffer) == kCVReturnSuccess, let buffer else { return nil }
        return fill(buffer, width: width, height: height, cover: cover, scale: scale, dy: dy)
    }

    private static func fill(_ buffer: CVPixelBuffer, width: Int, height: Int, cover: UIImage,
                             scale: CGFloat, dy: CGFloat) -> CVPixelBuffer? {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let cg = cover.cgImage else { return nil }
        let context = CGContext(
            data: base, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let context else { return nil }
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let coverAspect = CGFloat(cg.width) / CGFloat(cg.height)
        let frameAspect = CGFloat(width) / CGFloat(height)
        var dw: CGFloat, dh: CGFloat
        if coverAspect > frameAspect { dh = CGFloat(height); dw = dh * coverAspect }
        else { dw = CGFloat(width); dh = dw / coverAspect }
        dw *= scale; dh *= scale
        context.draw(cg, in: CGRect(x: (CGFloat(width) - dw) / 2,
                                    y: (CGFloat(height) - dh) / 2 + dy, width: dw, height: dh))
        return buffer
    }

    private static func prune() {
        let dir = cacheDir
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let sized = files.compactMap { url -> (URL, Int, Date)? in
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = v.fileSize, let date = v.contentModificationDate else { return nil }
            return (url, size, date)
        }
        var total = sized.reduce(0) { $0 + $1.1 }
        for (url, size, _) in sized.sorted(by: { $0.2 < $1.2 }) where total > 100 * 1024 * 1024 {
            try? FileManager.default.removeItem(at: url); total -= size
        }
    }
}

/// Real motion artwork: the moving cover for a release, matched
/// by song, artist and album name on public web pages and handed
/// to the lock screen as animated artwork. Every failure path
/// leaves the local slow-push cover in place and never touches
/// playback or lyrics.
///
/// The web pages embed their rendering data in a serialized-server-data
/// script block. That shape is undocumented, so parsing is fully
/// optional: a page that no longer parses simply means no motion cover.
enum MotionCoverPage {
    struct AlbumHit: Equatable, Sendable {
        let id: String
        let title: String
        let artists: [String]
    }

    struct SongHit: Equatable, Sendable {
        let albumID: String
        let title: String
        let artists: [String]
    }

    struct AlbumTrack: Equatable, Sendable {
        let title: String
        let artist: String
        /// Seconds; 0 when the page carries no duration.
        let duration: TimeInterval
    }

    struct Album: Equatable, Sendable {
        let id: String
        let title: String
        let artists: [String]
        let tracks: [AlbumTrack]
        /// HLS master playlists: tall (3:4) phone cut and square cut.
        let tallVideo: URL?
        let squareVideo: URL?
    }

    private typealias Object = [String: Any]

    private static func sections(in html: String) -> [Object]? {
        guard let marker = html.range(of: "id=\"serialized-server-data\""),
            let open = html.range(of: ">", range: marker.upperBound..<html.endIndex),
            let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
            let root = try? JSONSerialization.jsonObject(
                with: Data(html[open.upperBound..<close.lowerBound].utf8))
        else { return nil }
        let pages = (root as? [Object]) ?? ((root as? Object)?["data"] as? [Object])
        return (pages?.first?["data"] as? Object)?["sections"] as? [Object]
    }

    private static func items(_ section: Object) -> [Object] {
        section["items"] as? [Object] ?? []
    }

    private static func titles(_ links: Any?) -> [String] {
        (links as? [Object] ?? [])
            .compactMap { $0["title"] as? String }
            .filter { $0.isEmpty == false }
    }

    private static func descriptor(
        _ item: Object
    ) -> (kind: String, id: String, url: String)? {
        guard let value = item["contentDescriptor"] as? Object,
            let kind = value["kind"] as? String,
            let id = (value["identifiers"] as? Object)?["storeAdamID"] as? String
        else { return nil }
        return (kind, id, value["url"] as? String ?? "")
    }

    /// Search hits from a search page; nil when the page carries no
    /// data at all (as opposed to no results).
    static func search(_ html: String) -> (albums: [AlbumHit], songs: [SongHit])? {
        guard let sections = sections(in: html) else { return nil }
        var albums: [AlbumHit] = []
        var songs: [SongHit] = []
        var seenAlbums = Set<String>()
        var seenSongs = Set<String>()
        for item in sections.flatMap(items) {
            guard let found = descriptor(item) else { continue }
            let title =
                item["title"] as? String
                ?? titles(item["titleLinks"]).first ?? ""
            // The mixed top section labels rows instead of linking the
            // artist; typed sections repeat the hits with artist
            // links, so rows without artists are skipped.
            let artists = titles(item["subtitleLinks"])
            guard title.isEmpty == false, artists.isEmpty == false else { continue }
            switch found.kind {
            case "album":
                if seenAlbums.insert(found.id).inserted {
                    albums.append(AlbumHit(id: found.id, title: title, artists: artists))
                }
            case "song":
                // Song links point at the album page with a song query.
                guard let parts = URLComponents(string: found.url),
                    parts.path.contains("/album/"),
                    let album = parts.path.split(separator: "/").last.map(String.init),
                    Int(album) != nil,
                    seenSongs.insert(found.id).inserted
                else { continue }
                songs.append(SongHit(albumID: album, title: title, artists: artists))
            default:
                continue
            }
        }
        return (albums, songs)
    }

    static func album(_ html: String) -> Album? {
        guard let sections = sections(in: html),
            let header = sections.first(where: {
                ($0["id"] as? String)?.hasPrefix("album-detail-header") == true
            }).flatMap({ items($0).first }),
            let id = descriptor(header)?.id,
            let title = header["title"] as? String
        else { return nil }
        let artists = titles(header["subtitleLinks"])
        let tracks =
            sections
            .filter { ($0["id"] as? String)?.hasPrefix("track-list - ") == true }
            .flatMap(items)
            .compactMap { item -> AlbumTrack? in
                guard let title = item["title"] as? String else { return nil }
                return AlbumTrack(
                    title: title,
                    artist: item["artistName"] as? String ?? artists.first ?? "",
                    duration: (item["duration"] as? Double ?? 0) / 1000)
            }
        return Album(
            id: id, title: title, artists: artists, tracks: tracks,
            tallVideo: video(header["tallVideoArtwork"], key: "motionDetailTall"),
            squareVideo: video(header["videoArtwork"], key: "motionDetailSquare"))
    }

    private static func video(_ artwork: Any?, key: String) -> URL? {
        let crops = (artwork as? Object)?["dictionary"] as? Object
        guard let address = (crops?[key] as? Object)?["video"] as? String,
            let url = URL(string: address), url.scheme == "https"
        else { return nil }
        return url
    }
}

/// Text matching for motion covers. The moving artwork belongs to one
/// release, so the release must match: a wrong moving cover is worse
/// than the right still one.
enum MotionCoverMatch {
    /// Lowercased, width and diacritic folded, punctuation dropped.
    static func normalized(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil)
        return String(
            folded.unicodeScalars.filter {
                CharacterSet.alphanumerics.contains($0)
            })
    }

    /// Apple files singles with a Single suffix; other catalogs use
    /// the bare title.
    static func plainAlbum(_ title: String) -> String {
        title.replacingOccurrences(
            of: #"\s+-\s+(single|ep)$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive])
    }

    static func sameAlbum(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(plainAlbum(lhs))
        return left.isEmpty == false && left == normalized(plainAlbum(rhs))
    }

    /// Title equality after dropping a bracketed suffix such as a
    /// live or accompaniment tag from both sides.
    static func sameTitle(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(strippingBrackets(lhs))
        return left.isEmpty == false && left == normalized(strippingBrackets(rhs))
    }

    private static func strippingBrackets(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last, ")]}）】".contains(last),
              let open = trimmed.lastIndex(where: { "([（【".contains($0) })
        else { return title }
        return String(trimmed[..<open])
            .trimmingCharacters(in: .whitespaces)
    }

    /// Any credited artist on one side matches any on the other, by
    /// normalized equality or containment (featured-artist strings).
    static func artistsOverlap(_ lhs: [String], _ rhs: [String]) -> Bool {
        let left = lhs.map(normalized).filter { $0.isEmpty == false }
        let right = rhs.map(normalized).filter { $0.isEmpty == false }
        return left.contains { a in
            right.contains { b in a == b || a.contains(b) || b.contains(a) }
        }
    }

    /// The album page is the same release and carries this song at
    /// about the same length (durations may be missing either side).
    static func accepts(
        album: MotionCoverPage.Album,
        songTitle: String,
        artists: [String],
        albumTitle: String,
        duration: TimeInterval,
        requireAlbumTitle: Bool = true
    ) -> Bool {
        // 按歌名找到的专辑页可能是单曲版或合辑，专辑名对不上
        // 不代表封面不对：歌名、歌手、时长对上即可。
        if requireAlbumTitle {
            guard sameAlbum(album.title, albumTitle) else { return false }
        }
        return album.tracks.contains { track in
            guard sameTitle(track.title, songTitle) else { return false }
            guard artistsOverlap([track.artist] + album.artists, artists)
            else { return false }
            if duration > 0, track.duration > 0 {
                return abs(track.duration - duration) <= 3
            }
            return true
        }
    }
}

/// The HLS playlists behind a motion cover. Each rendition is one
/// fragmented MP4 addressed by byte ranges, so the whole file can be
/// saved and looped locally with no seam.
enum MotionCoverPlaylist {
    static let maximumWidth = 1100
    static let maximumBandwidth = 5_000_000

    /// The sharpest SDR rendition up to a phone width, HEVC preferred.
    static func variant(in master: String, at base: URL) -> URL? {
        struct Variant {
            let url: URL
            let width: Int
            let bandwidth: Int
            let hevc: Bool
        }
        let lines = master.split(whereSeparator: \.isNewline).map(String.init)
        let variants = zip(lines, lines.dropFirst()).compactMap { line, address -> Variant? in
            guard line.hasPrefix("#EXT-X-STREAM-INF:"),
                address.hasPrefix("#") == false,
                attribute("VIDEO-RANGE", in: line) ?? "SDR" == "SDR",
                let codecs = attribute("CODECS", in: line),
                codecs.hasPrefix("hvc1") || codecs.hasPrefix("avc1"),
                let width = attribute("RESOLUTION", in: line)?
                    .split(separator: "x").first.flatMap({ Int($0) }),
                let bandwidth =
                    (attribute("AVERAGE-BANDWIDTH", in: line)
                    ?? attribute("BANDWIDTH", in: line)).flatMap(Int.init),
                width <= maximumWidth, bandwidth <= maximumBandwidth,
                let url = URL(string: address, relativeTo: base)?.absoluteURL
            else { return nil }
            return Variant(
                url: url, width: width, bandwidth: bandwidth,
                hevc: codecs.hasPrefix("hvc1"))
        }
        // Near-identical widths are the same picture; codec and
        // bitrate decide between them.
        return variants.max {
            ($0.width / 50, $0.hevc ? 1 : 0, $0.bandwidth)
                < ($1.width / 50, $1.hevc ? 1 : 0, $1.bandwidth)
        }?.url
    }

    /// The single media file behind a rendition and its exact length;
    /// nil when the playlist uses several files or skips part of it.
    static func mediaFile(in playlist: String, at base: URL) -> (url: URL, length: Int64)? {
        var name: String?
        var end: Int64 = 0
        func take(_ range: String) -> Bool {
            let parts = range.split(separator: "@").compactMap { Int64($0) }
            guard let length = parts.first, length > 0,
                parts.count == 1 || parts[1] == end
            else { return false }
            end += length
            return true
        }
        var pending: String?
        for line in playlist.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-MAP:") {
                guard name == nil,
                    let uri = attribute("URI", in: line),
                    let range = attribute("BYTERANGE", in: line),
                    take(range)
                else { return nil }
                name = uri
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pending = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if line.hasPrefix("#") == false,
                line.trimmingCharacters(in: .whitespaces).isEmpty == false
            {
                guard line == name, let range = pending, take(range)
                else { return nil }
                pending = nil
            }
        }
        guard let name,
            let url = URL(string: name, relativeTo: base)?.absoluteURL
        else { return nil }
        return (url, end)
    }

    static func attribute(_ name: String, in line: String) -> String? {
        guard
            let match = line.range(
                of: "(?<=[:,])\(name)=(\"[^\"]*\"|[^,]*)",
                options: .regularExpression)
        else { return nil }
        return line[match]
            .dropFirst(name.count + 1)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}

/// Finds and caches motion covers. Lookups run in the background;
/// until one succeeds the still cover shows. Network failures are
/// held only briefly and never saved as no such album.
@MainActor
final class MotionCoverStore {
    static let shared = MotionCoverStore()

    nonisolated static var defaultDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("motion-covers", isDirectory: true)
    }

    nonisolated static func artistList(_ song: Song) -> [String] {
        var parts = [song.artist]
        for separator in [" / ", "/", "、", " & ", " feat. ", " feat ", " ft. ", "，", ","] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        var seen = Set<String>()
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    nonisolated static func firstArtist(_ song: Song) -> String {
        artistList(song).first ?? song.artist
    }

    struct Entry: Codable, Equatable {
        /// Video file name; nil when the release has no motion
        /// artwork (matched) or was not found at all.
        var file: String?
        var matched: Bool
        var checkedAt: Date
    }

    enum Outcome: Equatable, Sendable {
        case video(albumID: String, playlist: URL)
        case noVideo
        case unmatched
    }

    enum Failure: Error {
        case badResponse
        case unusablePlaylist
        case tooLarge
    }

    nonisolated static let maximumBytes: Int64 = 300 * 1024 * 1024
    nonisolated static let maximumFileBytes: Int64 = 30 * 1024 * 1024
    private static let noVideoLifetime: TimeInterval = 86_400
    private static let unmatchedLifetime: TimeInterval = 3_600
    private static let failureLifetime: TimeInterval = 5 * 60
    /// Album pages opened per song at most.
    private static let pageLimit = 4

    private let directory: URL
    private let session: URLSession
    private let now: () -> Date
    private var entries: [String: Entry]
    private var failures: [String: Date] = [:]
    private var inflight: [String: Task<URL?, Error>] = [:]
    /// Learned from the redirect when the storefront differs.
    private var storefront = "cn"

    init(
        directory: URL = MotionCoverStore.defaultDirectory,
        session: URLSession = MotionCoverStore.defaultSession,
        now: @escaping () -> Date = Date.init
    ) {
        self.directory = directory
        self.session = session
        self.now = now
        entries =
            (try? JSONDecoder().decode(
                [String: Entry].self,
                from: Data(contentsOf: directory.appendingPathComponent("index.json"))))
            ?? [:]
    }

    nonisolated private static let defaultSession: URLSession = {
        // Public pages, parsed once and kept: no cookies, no cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 120
        configuration.allowsConstrainedNetworkAccess = false
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/18.0 Safari/605.1.15"
        ]
        return URLSession(configuration: configuration)
    }()

    /// One key for every song of an album; nil when unknown.
    nonisolated static func albumKey(artist: String, albumTitle: String) -> String? {
        let album = MotionCoverMatch.normalized(albumTitle)
        let artistKey = MotionCoverMatch.normalized(artist)
        guard album.isEmpty == false, artistKey.isEmpty == false
        else { return nil }
        return "v2|\(artistKey)|\(album)"
    }

    private static func songKey(albumKey: String, songTitle: String) -> String {
        "\(albumKey)|\(MotionCoverMatch.normalized(songTitle))"
    }

    /// The saved video, without waiting.
    func cached(for song: Song) -> URL? {
        guard
            let key = Self.albumKey(
                artist: Self.firstArtist(song),
                albumTitle: song.album),
            let file = entries[key]?.file
        else { return nil }
        let url = directory.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The video for the song album, matched and downloaded as needed.
    func video(for song: Song) async -> URL? {
        guard
            let album = Self.albumKey(
                artist: Self.firstArtist(song),
                albumTitle: song.album)
        else { return nil }
        if let url = cached(for: song) {
            try? FileManager.default.setAttributes(
                [.modificationDate: now()], ofItemAtPath: url.path)
            return url
        }
        let songKey = Self.songKey(albumKey: album, songTitle: song.name)
        if isCurrent(entries[album]) || isCurrent(entries[songKey]) {
            return nil
        }
        if let failed = failures[songKey],
            now().timeIntervalSince(failed) < Self.failureLifetime
        {
            return nil
        }
        // Not tied to the caller: skipping quickly must not throw
        // away a lookup the next song of the album would restart.
        let task =
            inflight[songKey]
            ?? Task {
                try await self.load(song, album: album, song: songKey)
            }
        inflight[songKey] = task
        defer { if inflight[songKey] == task { inflight[songKey] = nil } }
        do {
            return try await task.value
        } catch {
            failures[songKey] = now()
            return nil
        }
    }

    private func load(_ track: Song, album: String, song: String) async throws -> URL? {
        switch try await find(track) {
        case .video(let albumID, let playlist):
            let name = "\(albumID).mp4"
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) == false {
                try await download(playlist, to: url)
            }
            entries[album] = Entry(file: name, matched: true, checkedAt: now())
            trim(keeping: name)
            save()
            return url
        case .noVideo:
            entries[album] = Entry(file: nil, matched: true, checkedAt: now())
        case .unmatched:
            entries[song] = Entry(file: nil, matched: false, checkedAt: now())
        }
        save()
        return nil
    }

    private func isCurrent(_ entry: Entry?) -> Bool {
        guard let entry, entry.file == nil else { return false }
        let lifetime =
            entry.matched
            ? Self.noVideoLifetime : Self.unmatchedLifetime
        return now().timeIntervalSince(entry.checkedAt) < lifetime
    }

    private func save() {
        entries = entries.filter {
            $0.value.file != nil || isCurrent($0.value)
        }
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(
            to: directory.appendingPathComponent("index.json"),
            options: .atomic)
    }

    /// Drops longest-unused videos once the folder outgrows its cap.
    private func trim(keeping current: String) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files =
            ((try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys))) ?? [])
            .filter { $0.pathExtension == "mp4" }
            .compactMap { url in
                (try? url.resourceValues(forKeys: keys)).map {
                    (
                        url: url, size: Int64($0.fileSize ?? 0),
                        used: $0.contentModificationDate ?? .distantPast
                    )
                }
            }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.used < $1.used })
        where total > Self.maximumBytes
            && file.url.lastPathComponent != current
        {
            try? FileManager.default.removeItem(at: file.url)
            entries = entries.filter {
                $0.value.file != file.url.lastPathComponent
            }
            total -= file.size
        }
    }

    // MARK: - Matching

    private func find(_ track: Song) async throws -> Outcome {
        let artist = Self.firstArtist(track)
        guard track.album.isEmpty == false, artist.isEmpty == false
        else { return .unmatched }
        var opened = Set<String>()
        var matched = false

        func open(_ ids: [String],
                  requireAlbumTitle: Bool = true) async throws -> Outcome? {
            for id in ids
            where opened.count < Self.pageLimit
                && opened.insert(id).inserted
            {
                try Task.checkCancellation()
                guard
                    let album = MotionCoverPage.album(
                        try await page("album/\(id)")),
                    MotionCoverMatch.accepts(
                        album: album,
                        songTitle: track.name,
                        artists: Self.artistList(track),
                        albumTitle: track.album,
                        duration: Double(track.durationMS) / 1000,
                        requireAlbumTitle: requireAlbumTitle)
                else { continue }
                matched = true
                if let playlist = album.tallVideo ?? album.squareVideo {
                    return .video(albumID: album.id, playlist: playlist)
                }
            }
            return nil
        }

        // By album first: its page settles both questions at once.
        if let hits = MotionCoverPage.search(
            try await page(
                "search",
                query: [
                    URLQueryItem(
                        name: "term",
                        value: "\(track.album) \(artist)")
                ]))
        {
            let albums = hits.albums.filter {
                MotionCoverMatch.sameAlbum($0.title, track.album)
                    && MotionCoverMatch.artistsOverlap(
                        $0.artists, Self.artistList(track))
            }
            // Exact title before an edition whose cover differs.
            let exact = albums.filter {
                MotionCoverMatch.normalized(
                    MotionCoverMatch.plainAlbum($0.title))
                    == MotionCoverMatch.normalized(
                        MotionCoverMatch.plainAlbum(track.album))
            }
            if let found = try await open(
                (exact.isEmpty ? albums : exact).map(\.id))
            {
                return found
            }
        }
        if matched { return .noVideo }
        // Compilations, albums under another artist: by the song.
        if let hits = MotionCoverPage.search(
            try await page(
                "search",
                query: [
                    URLQueryItem(
                        name: "term",
                        value: "\(track.name) \(artist)")
                ]))
        {
            let songs = hits.songs.filter {
                MotionCoverMatch.sameTitle($0.title, track.name)
                    && MotionCoverMatch.artistsOverlap(
                        $0.artists, Self.artistList(track))
            }
            if let found = try await open(songs.map(\.albumID),
                                          requireAlbumTitle: false) {
                return found
            }
        }
        return matched ? .noVideo : .unmatched
    }

    // MARK: - Network

    /// Apple redirects other regions to the visitor storefront,
    /// dropping the search; the redirect tells which storefront to
    /// ask instead, so retry once with the learned code.
    private func page(
        _ path: String, query: [URLQueryItem] = []
    ) async throws -> String {
        for _ in 0..<2 {
            var address = URLComponents(
                string: "https://music.apple.com/\(storefront)/\(path)")
            if query.isEmpty == false { address?.queryItems = query }
            guard let url = address?.url else { throw Failure.badResponse }
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse
            else { throw Failure.badResponse }
            if http.statusCode == 404 { return "" }
            guard (200..<300).contains(http.statusCode)
            else { throw Failure.badResponse }
            if let landed = Self.storefrontCode(in: http.url),
                landed != storefront
            {
                storefront = landed
                continue
            }
            return String(decoding: data, as: UTF8.self)
        }
        throw Failure.badResponse
    }

    nonisolated static func storefrontCode(in url: URL?) -> String? {
        guard let code = url?.pathComponents.dropFirst().first,
            code.count == 2,
            code.allSatisfy({ $0.isASCII && $0.isLowercase })
        else { return nil }
        return code
    }

    private func download(_ master: URL, to destination: URL) async throws {
        guard
            let variant = MotionCoverPlaylist.variant(
                in: try await text(master), at: master),
            let media = MotionCoverPlaylist.mediaFile(
                in: try await text(variant), at: variant)
        else { throw Failure.unusablePlaylist }
        guard media.length <= Self.maximumFileBytes
        else { throw Failure.tooLarge }
        let (file, response) = try await session.download(from: media.url)
        defer { try? FileManager.default.removeItem(at: file) }
        let size =
            (try? FileManager.default.attributesOfItem(
                atPath: file.path)[.size] as? NSNumber)?.int64Value
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            size == media.length
        else { throw Failure.badResponse }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private func text(_ url: URL) async throws -> String {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200
        else { throw Failure.badResponse }
        return String(decoding: data, as: UTF8.self)
    }
}
