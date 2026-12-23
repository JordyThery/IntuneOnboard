import AppKit
import OnboardCore
import SwiftUI

/// Renders an `IconSpec`. Unresolvable icons show a placeholder symbol;
/// apps often are not installed yet when provisioning starts.
struct ItemIcon: View {
    let spec: IconSpec?
    var fallbackSymbol = "app.dashed"
    var size: CGFloat = 32
    /// Symbols use the tint by default; set white for use on the accent colour.
    var symbolStyle: AnyShapeStyle?

    var body: some View {
        switch spec {
        case .symbol(let name):
            symbol(name)
        case .named(let name):
            image(NSImage(named: name))
        case .path(let path):
            image(FileManager.default.fileExists(atPath: path)
                ? NSWorkspace.shared.icon(forFile: path)
                : nil)
        case .bundleID(let identifier):
            image(NSWorkspace.shared.applicationIcon(bundleIdentifier: identifier))
        case .remote(let url):
            RemoteIcon(url: url, size: size) { symbol(fallbackSymbol) }
        case nil:
            symbol(fallbackSymbol)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.72))
            .foregroundStyle(symbolStyle ?? AnyShapeStyle(.tint))
            .frame(width: size, height: size)
    }

    @ViewBuilder
    private func image(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            symbol(fallbackSymbol)
        }
    }
}

/// Downloads each icon URL once per process. `AsyncImage` would refetch on
/// every view rebuild, which happens on every progress update. After a
/// network error the placeholder shows and the download is tried again.
struct RemoteIcon<Fallback: View>: View {
    let url: URL
    let size: CGFloat
    @ViewBuilder var fallback: Fallback

    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                fallback
            } else {
                // Reserve the space while loading.
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            while !Task.isCancelled {
                switch await RemoteIconCache.shared.lookup(url) {
                case .image(let cached):
                    image = cached
                    return
                case .failed:
                    failed = true
                    return
                case .retryLater:
                    failed = true
                    try? await Task.sleep(for: RemoteIconCache.retryInterval)
                }
            }
        }
    }
}

/// Process-wide icon cache. An HTTP error or data that is not an image
/// is final; a network error (common during Setup Assistant before the
/// network is up) is tried again later, up to `maxAttempts` in all.
actor RemoteIconCache {
    static let shared = RemoteIconCache()
    static let retryInterval: Duration = .seconds(15)
    static let maxAttempts = 5

    enum Lookup {
        case image(NSImage)
        case failed
        case retryLater
    }

    private let fetch: @Sendable (URL) async throws -> (Data, URLResponse)
    private let now: @Sendable () -> ContinuousClock.Instant
    private var images: [URL: NSImage] = [:]
    private var failedForGood: Set<URL> = []
    private var attempts: [URL: Int] = [:]
    /// Views asking before this time get `.retryLater` without a download.
    private var notBefore: [URL: ContinuousClock.Instant] = [:]

    init(
        fetch: @escaping @Sendable (URL) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(from: $0) },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.fetch = fetch
        self.now = now
    }

    func lookup(_ url: URL) async -> Lookup {
        if let cached = images[url] { return .image(cached) }
        if failedForGood.contains(url) { return .failed }
        if let notBefore = notBefore[url], now() < notBefore { return .retryLater }
        // Claimed before the download, so other views wait for this one.
        notBefore[url] = now() + Self.retryInterval
        attempts[url, default: 0] += 1

        do {
            let (data, response) = try await fetch(url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                OnboardLog.app.notice("icon \(url.lastPathComponent, privacy: .public): HTTP \(http.statusCode)")
                failedForGood.insert(url)
                return .failed
            }
            guard let image = NSImage(data: data) else {
                OnboardLog.app.notice("icon \(url.lastPathComponent, privacy: .public): not an image")
                failedForGood.insert(url)
                return .failed
            }
            images[url] = image
            return .image(image)
        } catch {
            let attempt = attempts[url] ?? 1
            OnboardLog.app.notice("""
            icon \(url.lastPathComponent, privacy: .public) failed (attempt \(attempt) of \(Self.maxAttempts)): \
            \(error.localizedDescription, privacy: .public)
            """)
            if attempt >= Self.maxAttempts {
                failedForGood.insert(url)
                return .failed
            }
            return .retryLater
        }
    }
}

private extension NSWorkspace {
    /// nil while the app is not yet installed.
    func applicationIcon(bundleIdentifier: String) -> NSImage? {
        guard let url = urlForApplication(withBundleIdentifier: bundleIdentifier) else { return nil }
        return icon(forFile: url.path)
    }
}
