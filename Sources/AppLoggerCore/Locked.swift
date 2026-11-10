import Foundation

/// A value protected by a lock. `Mutex` needs iOS 18, so this wraps `NSLock`.
package final class Locked<State>: @unchecked Sendable {
    private var state: State
    private let lock = NSLock()

    package init(_ state: State) {
        self.state = state
    }

    package func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    package var value: State { withLock { $0 } }
}
