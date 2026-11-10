import AppLoggerCore
import SwiftUI

private struct AppLoggerKey: EnvironmentKey {
    static let defaultValue = AppLogger.disabled
}

extension EnvironmentValues {
    /// The logger for this view hierarchy. Defaults to `AppLogger.disabled`, so previews and
    /// tests work without setup.
    public var appLogger: AppLogger {
        get { self[AppLoggerKey.self] }
        set { self[AppLoggerKey.self] = newValue }
    }
}

extension View {
    /// Injects `logger` for this view and its descendants: `@Environment(\.appLogger) var logger`.
    public func appLogger(_ logger: AppLogger) -> some View {
        environment(\.appLogger, logger)
    }
}

extension LogLevel {
    /// A colour for badges in the viewer.
    public var color: Color {
        switch self {
        case .trace: .gray
        case .debug: .secondary
        case .info: .blue
        case .notice: .teal
        case .warning: .orange
        case .error: .red
        case .critical: .purple
        }
    }
}
