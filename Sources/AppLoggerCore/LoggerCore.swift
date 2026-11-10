import Foundation

/// Counters describing what a logger has done since it was created.
public struct LoggerDiagnostics: Sendable, Hashable {
    /// Records that passed the level checks and were handed to destinations.
    public var recordsDispatched: UInt64 = 0
    /// Records dropped because the queue was full or the logger was shut down.
    public var recordsDropped: UInt64 = 0
    /// Thrown errors per destination id.
    public var destinationFailures: [String: Int] = [:]
    public var lastFailure: DestinationFailure?

    public init(
        recordsDispatched: UInt64 = 0, recordsDropped: UInt64 = 0,
        destinationFailures: [String: Int] = [:], lastFailure: DestinationFailure? = nil
    ) {
        self.recordsDispatched = recordsDispatched
        self.recordsDropped = recordsDropped
        self.destinationFailures = destinationFailures
        self.lastFailure = lastFailure
    }
}

/// Shared state behind every copy of an `AppLogger`.
///
/// Records get their sequence number and are enqueued under one lock, so the queue order equals
/// the sequence order. One detached task drains the queue in batches and calls the queued
/// destinations one record at a time. Immediate destinations are called on the logging thread
/// after enqueueing.
final class LoggerCore: Sendable {
    let subsystem: String
    let defaultCategory: String
    let isEnabled: Bool
    let redactor: Redactor
    let lowestDestinationLevel: LogLevel
    private let immediate: [any ImmediateLogDestination]
    private let hasQueuedDestinations: Bool
    private let levels: Locked<LevelPolicy>
    private let failures: Locked<(counts: [String: Int], last: DestinationFailure?)>
    private let queue: LogQueue?

    init(configuration: LoggerConfiguration) {
        subsystem = configuration.subsystem
        defaultCategory = configuration.defaultCategory
        redactor = configuration.redactor
        levels = Locked(configuration.levels)
        let failures = Locked<(counts: [String: Int], last: DestinationFailure?)>(([:], nil))
        self.failures = failures

        let destinations = configuration.destinations
        isEnabled = configuration.isEnabled && !destinations.isEmpty
        lowestDestinationLevel = destinations.map(\.minimumLevel).min() ?? .critical
        immediate = destinations.compactMap { $0 as? any ImmediateLogDestination }
        let queued = destinations.filter { !($0 is any ImmediateLogDestination) }
        hasQueuedDestinations = !queued.isEmpty

        guard isEnabled else {
            queue = nil
            return
        }
        // Flushes go through the queue too, so it exists even when every destination is immediate.
        let queue = LogQueue(capacity: configuration.queueCapacity)
        self.queue = queue
        let onError = configuration.onDestinationError

        Task.detached(priority: .utility) {
            func report(_ destination: any LogDestination, _ error: any Error) {
                let failure = DestinationFailure(
                    destinationID: destination.id, message: String(describing: error), date: Date())
                failures.withLock {
                    $0.counts[destination.id, default: 0] += 1
                    $0.last = failure
                }
                onError?(failure)
            }
            while let batch = await queue.next() {
                for item in batch {
                    switch item {
                    case .record(let record):
                        for destination in queued where record.level >= destination.minimumLevel {
                            do { try await destination.write(record) } catch { report(destination, error) }
                        }
                    case .flush(let waiter):
                        for destination in destinations {
                            do { try await destination.flush() } catch { report(destination, error) }
                        }
                        waiter.resume()
                    }
                }
            }
        }
    }

    deinit {
        queue?.finish()
    }

    var levelPolicy: LevelPolicy { levels.value }

    func updateLevels(_ body: (inout LevelPolicy) -> Void) {
        levels.withLock { body(&$0) }
    }

    func accepts(_ level: LogLevel, category: String) -> Bool {
        guard isEnabled, level >= lowestDestinationLevel else { return false }
        return level >= levels.withLock { $0.threshold(for: category) }
    }

    func dispatch(_ record: LogRecord) {
        guard let queue else { return }
        var record = record
        queue.enqueue(&record, deliver: hasQueuedDestinations)
        for destination in immediate where record.level >= destination.minimumLevel {
            destination.writeImmediately(record)
        }
    }

    func flush() async {
        guard let queue else { return }
        await withCheckedContinuation { waiter in
            if !queue.enqueueFlush(waiter) { waiter.resume() }
        }
    }

    func shutdown() async {
        await flush()
        queue?.finish()
    }

    var diagnostics: LoggerDiagnostics {
        let counters = queue?.counters ?? (dispatched: 0, dropped: 0)
        let failures = failures.value
        return LoggerDiagnostics(
            recordsDispatched: counters.dispatched, recordsDropped: counters.dropped,
            destinationFailures: failures.counts, lastFailure: failures.last)
    }
}

/// A bounded multi-producer, single-consumer queue.
///
/// Producers append under a lock and only wake the consumer when it's idle, and the consumer
/// takes everything pending at once, so a burst of records costs one task resumption rather
/// than one per record.
final class LogQueue: Sendable {
    enum Item: Sendable {
        case record(LogRecord)
        case flush(CheckedContinuation<Void, Never>)
    }

    private struct State {
        var items: [Item] = []
        var waiter: CheckedContinuation<[Item]?, Never>?
        var isFinished = false
        var sequence: UInt64 = 0
        var dispatched: UInt64 = 0
        var dropped: UInt64 = 0
    }

    private let state = Locked(State())
    private let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
    }

    /// Numbers `record` and enqueues it. Full or finished queues drop it; the sequence number is
    /// still used, so gaps in a destination's sequence numbers show dropped records.
    func enqueue(_ record: inout LogRecord, deliver: Bool) {
        let wake = state.withLock { state -> (CheckedContinuation<[Item]?, Never>, [Item])? in
            state.sequence &+= 1
            state.dispatched &+= 1
            record.sequence = state.sequence
            guard deliver else { return nil }  // Only immediate destinations: just number it.
            guard !state.isFinished, state.items.count < capacity else {
                state.dropped &+= 1
                return nil
            }
            state.items.append(.record(record))
            return takeWaiter(&state)
        }
        if let (waiter, batch) = wake { waiter.resume(returning: batch) }
    }

    /// Enqueues a flush marker, ignoring the capacity. Returns `false` if the queue is finished.
    func enqueueFlush(_ waiter: CheckedContinuation<Void, Never>) -> Bool {
        let result = state.withLock { state -> (Bool, (CheckedContinuation<[Item]?, Never>, [Item])?) in
            guard !state.isFinished else { return (false, nil) }
            state.items.append(.flush(waiter))
            return (true, takeWaiter(&state))
        }
        if let (consumer, batch) = result.1 { consumer.resume(returning: batch) }
        return result.0
    }

    /// The next batch, or `nil` once the queue is finished and drained.
    func next() async -> [Item]? {
        await withCheckedContinuation { consumer in
            let ready = state.withLock { state -> [Item]?? in
                if !state.items.isEmpty {
                    defer { state.items.removeAll(keepingCapacity: true) }
                    return .some(state.items)
                }
                if state.isFinished { return .some(nil) }
                state.waiter = consumer
                return nil
            }
            if let ready { consumer.resume(returning: ready) }
        }
    }

    func finish() {
        let waiter = state.withLock { state -> CheckedContinuation<[Item]?, Never>? in
            state.isFinished = true
            defer { state.waiter = nil }
            return state.waiter  // Only set while `items` is empty, so nothing is lost.
        }
        waiter?.resume(returning: nil)
    }

    var counters: (dispatched: UInt64, dropped: UInt64) {
        state.withLock { ($0.dispatched, $0.dropped) }
    }

    private func takeWaiter(_ state: inout State) -> (CheckedContinuation<[Item]?, Never>, [Item])? {
        guard let waiter = state.waiter else { return nil }
        state.waiter = nil
        defer { state.items.removeAll(keepingCapacity: true) }
        return (waiter, state.items)
    }
}
