import Observation

/// The value `read` gives now, and again after each change to anything it
/// reads, as `Observations` gives from macOS 26 on. Roga also runs on macOS 15,
/// which doesn't have `Observations`, so this does the same with
/// `withObservationTracking`. Changes that come while the loop over the values
/// is still busy with the last one count as one.
///
/// It stops watching once nothing iterates over the values any more, as when
/// the task that loops over them is cancelled.
func observedValues<Value: Sendable>(_ read: @escaping @MainActor () -> Value) -> AsyncStream<Value> {
    let (values, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
    let watcher = ValueWatcher(read: read, continuation: continuation)
    continuation.onTermination = { _ in
        Task { @MainActor in watcher.stop() }
    }
    watcher.watch()
    return values
}

/// Reads the value and hands it on, then reads it again after the next change.
private final class ValueWatcher<Value: Sendable> {
    private var read: (@MainActor () -> Value)?
    private let continuation: AsyncStream<Value>.Continuation

    init(read: @escaping @MainActor () -> Value, continuation: AsyncStream<Value>.Continuation) {
        self.read = read
        self.continuation = continuation
    }

    func watch() {
        guard let read else { return }
        // The change hasn't been made yet when `onChange` runs, so the value
        // is read again on the main actor's next turn, once it has.
        let value = withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
        continuation.yield(value)
    }

    func stop() {
        read = nil
    }
}
