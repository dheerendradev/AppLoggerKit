import Foundation

/// Readable one-line output for the Xcode console.
///
/// Formatting and printing happen on the logger's background task, not the calling thread.
/// Private metadata is shown unless `redactPrivateValues` is set; sensitive values never reach
/// any destination.
public struct ConsoleDestination: LogDestination {
    public let id: String
    public let minimumLevel: LogLevel
    public var formatter: TextLogFormatter
    public var redactPrivateValues: Bool
    private let output: @Sendable (String) -> Void

    /// - Parameter output: Receives each formatted line. Defaults to standard output.
    public init(
        id: String = "console",
        minimumLevel: LogLevel = .trace,
        formatter: TextLogFormatter = TextLogFormatter(),
        redactPrivateValues: Bool = false,
        output: @escaping @Sendable (String) -> Void = { print($0) }
    ) {
        self.id = id
        self.minimumLevel = minimumLevel
        self.formatter = formatter
        self.redactPrivateValues = redactPrivateValues
        self.output = output
    }

    public func write(_ record: LogRecord) async throws {
        output(formatter.format(redactPrivateValues ? Redactor.strict.redact(record) : record))
    }
}
