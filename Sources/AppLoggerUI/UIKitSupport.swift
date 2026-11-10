#if canImport(UIKit) && !os(watchOS)
    import AppLoggerFile
    import SwiftUI
    import UIKit

    extension UIActivityViewController {
        /// A share sheet for an exported log file.
        public convenience init(logExport: LogExport) {
            self.init(activityItems: [logExport.url], applicationActivities: nil)
        }
    }

    /// `LogViewer` in a navigation stack, for UIKit apps.
    ///
    /// ```swift
    /// present(LogViewerViewController(store: fileDestination.store), animated: true)
    /// ```
    public final class LogViewerViewController: UIHostingController<AnyView> {
        public init(reader: LogReader, exporter: LogExporter? = nil, limit: Int = 500) {
            super.init(rootView: AnyView(NavigationStack {
                LogViewer(reader: reader, exporter: exporter, limit: limit)
            }))
        }

        public convenience init(store: FileLogStore, limit: Int = 500) {
            self.init(reader: LogReader(store: store), exporter: LogExporter(store: store), limit: limit)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }
    }
#endif
