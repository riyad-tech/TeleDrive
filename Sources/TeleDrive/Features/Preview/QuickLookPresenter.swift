import AppKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI
import TeleDriveCore

/// Bridges SwiftUI file selections to macOS's native `QLPreviewPanel`.
@MainActor
public final class QuickLookPresenter: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = QuickLookPresenter()

    private var previewURLs: [NSURL] = []

    private override init() {
        super.init()
    }

    public func present(urls: [URL]) {
        guard !urls.isEmpty else { return }
        previewURLs = urls.map { $0 as NSURL }
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        if panel.isVisible {
            panel.orderFront(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    public nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    public nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewURLs[index] }
    }
}

/// In-memory thumbnail cache to avoid regenerating `QLThumbnailGenerator` bitmaps during grid scrolling.
@MainActor
private final class ThumbnailMemoryCache {
    static let shared = ThumbnailMemoryCache()
    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 200
        return c
    }()

    func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

/// Renders a native macOS Quick Look thumbnail when a local/cached file is available, falling back cleanly to an SF Symbol.
struct FileThumbnailView: View {
    let file: DriveFile
    let cachedURL: URL?
    let size: CGFloat

    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: file.symbol)
                    .font(.system(size: size * 0.45, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: size, height: size)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: cachedURL) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        guard let url = cachedURL else {
            thumbnail = nil
            return
        }
        let cacheKey = "\(url.path)_\(Int(size))"
        if let hit = ThumbnailMemoryCache.shared.image(forKey: cacheKey) {
            thumbnail = hit
            return
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: size, height: size),
            scale: scale,
            representationTypes: .thumbnail
        )
        let image: NSImage? = await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.nsImage)
            }
        }
        if let image {
            ThumbnailMemoryCache.shared.store(image, forKey: cacheKey)
        }
        thumbnail = image
    }
}
