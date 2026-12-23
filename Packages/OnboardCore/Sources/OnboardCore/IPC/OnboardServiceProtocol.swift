import Foundation

/// The daemon's XPC interface. Payloads are JSON.
@objc public protocol OnboardServiceProtocol {
    /// Current progress, as a JSON `ProgressSnapshot`.
    func fetchProgress(reply: @escaping @Sendable (Data?) -> Void)

    /// Runs failed provisioning items again. Replies true if a run started.
    func retryFailedItems(reply: @escaping @Sendable (Bool) -> Void)

    /// Continue anyway over Setup Assistant: logs the failed item ids and
    /// stops relaunching the UI. Writes no marker.
    func recordContinueAnyway(failedItemIDs: [String], reply: @escaping @Sendable (Bool) -> Void)

    /// Stops relaunching the UI for this run (⌃⌥⌘Q). Provisioning continues.
    func suppressUIRelaunch(reply: @escaping @Sendable (Bool) -> Void)

    /// The window over Setup Assistant shows the result and closes by
    /// itself in a few seconds. The daemon does not launch it again during
    /// Setup Assistant, and stays running until the window has closed.
    func recordSetupAssistantWindowClosing(reply: @escaping @Sendable (Bool) -> Void)

    /// That window has now closed.
    func recordSetupAssistantWindowClosed(reply: @escaping @Sendable (Bool) -> Void)

    /// Downloads the wallpaper item's source at `sourceIndex` to the shared
    /// location. The URL comes from the daemon's configuration. Replies with a
    /// JSON `RootOperationReply`.
    func fetchWallpaper(itemID: String, sourceIndex: Int, reply: @escaping @Sendable (Data?) -> Void)

    /// Removes the calling user (taken from the connection, not the
    /// message) from the admin group, unless excluded by the item. The name
    /// is kept for compatibility between app and daemon versions. Replies
    /// with a JSON `RootOperationReply`.
    func demoteConsoleUser(itemID: String, reply: @escaping @Sendable (Data?) -> Void)
}

/// The result of a root operation.
public struct RootOperationReply: Codable, Sendable {
    public var ok: Bool
    /// fetchWallpaper: the local path. demoteConsoleUser: "demoted" or "notNeeded".
    public var value: String?
    public var message: String?

    public init(ok: Bool, value: String? = nil, message: String? = nil) {
        self.ok = ok
        self.value = value
        self.message = message
    }

    public static func encoded(ok: Bool, value: String? = nil, message: String? = nil) -> Data? {
        try? JSONEncoder().encode(RootOperationReply(ok: ok, value: value, message: message))
    }

    public static func decode(_ data: Data?) -> RootOperationReply? {
        data.flatMap { try? JSONDecoder().decode(RootOperationReply.self, from: $0) }
    }
}

public enum OnboardServiceCoding {
    public static func encode(_ snapshot: ProgressSnapshot) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(snapshot)
    }

    public static func decode(_ data: Data) -> ProgressSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ProgressSnapshot.self, from: data)
    }
}
