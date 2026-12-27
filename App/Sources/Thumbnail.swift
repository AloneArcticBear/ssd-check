//claude
import AppKit
import QuickLookThumbnailing
import SwiftUI

@MainActor
final class ThumbnailLoader: ObservableObject {
    @Published var image: NSImage?
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 600
        return cache
    }()

    func load(_ node: Node, size: CGFloat) async {
        let path = node.path
        let key = "\(Int(size)) \(path)" as NSString
        if let cached = Self.cache.object(forKey: key) { image = cached; return }
        image = NSWorkspace.shared.icon(forFile: path)

        // Reine Cloud-Dateien nicht anfassen, die Vorschau würde sie herunterladen.
        var status = stat()
        guard node.kind == .file, lstat(path, &status) == 0, status.st_flags & 0x4000_0000 == 0 else { return }
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path),
                                                   size: CGSize(width: size, height: size), scale: 2,
                                                   representationTypes: .thumbnail)
        guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
              !Task.isCancelled else { return }
        Self.cache.setObject(result.nsImage, forKey: key)
        image = result.nsImage
    }
}

struct Thumbnail: View {
    let node: Node
    let size: CGFloat
    @StateObject private var loader = ThumbnailLoader()

    var body: some View {
        Group {
            if node.kind == .smallFiles {
                Image(systemName: "doc.on.doc").resizable().scaledToFit().foregroundStyle(.secondary).padding(size * 0.15)
            } else if let image = loader.image {
                Image(nsImage: image).resizable().scaledToFit()
                    .shadow(color: .black.opacity(node.kind == .file ? 0.3 : 0), radius: 1)
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .task(id: node.id) { if node.kind != .smallFiles { await loader.load(node, size: size) } }
    }
}
