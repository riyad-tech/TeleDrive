import AppKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI
import TeleDriveCore

/// Bridges SwiftUI file selections to macOS's native `QLPreviewPanel` with proper lifecycle,
/// Spacebar toggle/dismissal, keyboard navigation, and Swift 6 strict concurrency safety.
@MainActor
public final class QuickLookPresenter: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = QuickLookPresenter()

    private var previewURLs: [NSURL] = []

    private override init() {
        super.init()
    }

    public var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false)
    }

    /// Presents `urls` in native macOS Quick Look, or updates the open panel cleanly.
    public func present(urls: [URL], currentIndex: Int = 0) {
        guard !urls.isEmpty else { return }
        previewURLs = urls.map { $0 as NSURL }
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        if currentIndex >= 0 && currentIndex < previewURLs.count {
            panel.currentPreviewItemIndex = currentIndex
        }
        if panel.isVisible {
            panel.orderFront(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Toggles Quick Look for Spacebar behavior: dismisses if already showing the same URL, otherwise presents.
    public func toggle(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let incoming = urls.map { $0 as NSURL }
        if isVisible && previewURLs == incoming {
            dismiss()
        } else {
            present(urls: urls)
        }
    }

    public func dismiss() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared(),
              panel.isVisible else { return }
        panel.orderOut(nil)
    }

    public nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    public nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let item: NSURL = MainActor.assumeIsolated {
            guard index >= 0 && index < previewURLs.count else { return NSURL() }
            return previewURLs[index]
        }
        return item
    }

    public nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        // Spacebar (49) or Escape (53) dismisses Quick Look cleanly.
        if event.keyCode == 49 || event.keyCode == 53 {
            MainActor.assumeIsolated {
                self.dismiss()
            }
            return true
        }
        return false
    }
}

/// SwiftUI wrapper around `QLPreviewView` for inline native previews inside the Universal Preview Sheet.
struct InlineQuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ nsView: QLPreviewView, context: Context) {
        if (nsView.previewItem as? URL) != url {
            nsView.previewItem = url as NSURL
            nsView.refreshPreviewItem()
        }
    }
}

/// In-memory thumbnail cache to avoid regenerating `QLThumbnailGenerator` bitmaps during grid scrolling.
@MainActor
private final class ThumbnailMemoryCache {
    static let shared = ThumbnailMemoryCache()
    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 250
        return c
    }()

    func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

/// Renders a native macOS Quick Look thumbnail (images, PDFs, videos, Office docs) when cached,
/// cancelling cleanly when switching files and falling back to an SF Symbol.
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
        .task(id: "\(file.id)_\(cachedURL?.path ?? "none")_\(Int(size))") {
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
        guard !Task.isCancelled else { return }
        if let image {
            ThumbnailMemoryCache.shared.store(image, forKey: cacheKey)
        }
        thumbnail = image
    }
}
