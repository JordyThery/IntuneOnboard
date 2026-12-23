import Foundation

/// Why the app is asked to quit, from the quit Apple event's `kAEQuitReason`
/// parameter. Used so `allowQuit: false` and the window over Setup Assistant
/// block a plain Quit but never a logout, restart or shutdown.
public enum QuitReason: Equatable, Sendable {
    /// ⌘Q, Quit in the Dock, or a quit with no reason given.
    case quit
    case logOut
    case restart
    case shutDown

    /// `kAEQuitReason` values from AERegistry.h.
    private static let logOutCode: UInt32 = 0x6C6F_676F       // 'logo' kAELogOut
    private static let reallyLogOutCode: UInt32 = 0x726C_676F // 'rlgo' kAEReallyLogOut
    private static let restartCode: UInt32 = 0x7265_7374      // 'rest' kAERestart
    private static let showRestartCode: UInt32 = 0x7272_7374  // 'rrst' kAEShowRestartDialog
    private static let shutDownCode: UInt32 = 0x7368_7574     // 'shut' kAEShutDown
    private static let showShutDownCode: UInt32 = 0x7273_646E // 'rsdn' kAEShowShutdownDialog

    public init(quitReasonCode code: UInt32?) {
        switch code {
        case Self.logOutCode, Self.reallyLogOutCode: self = .logOut
        case Self.restartCode, Self.showRestartCode: self = .restart
        case Self.shutDownCode, Self.showShutDownCode: self = .shutDown
        default: self = .quit
        }
    }

    /// Whether a window that refuses Quit lets this request through. At
    /// login every end of the session goes through; over Setup Assistant a
    /// restart or shutdown does (there is no logout there).
    public func endsSession(overSetupAssistant: Bool) -> Bool {
        switch self {
        case .quit: false
        case .logOut: !overSetupAssistant
        case .restart, .shutDown: true
        }
    }
}
