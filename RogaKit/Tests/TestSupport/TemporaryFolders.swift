import Foundation
import Synchronization

/// The temporary folders the tests make, to remove once nothing uses them, so
/// that runs of the tests don't fill the temporary folder. Before every helper
/// added its folders here, runs of the tests had left more than 100,000 of
/// them behind.
///
/// A helper that makes a folder for one test adds it to `forThisTest`. In a
/// suite with the `.removesTemporaryFolders` trait, that's the test's own set,
/// which goes when the test ends. Elsewhere it's `forThisRun`. A folder that
/// several tests share, such as a fixture built once for the run, always goes
/// in `forThisRun`.
public nonisolated final class TemporaryFolders: Sendable {
    private let paths = Mutex<[String]>([])

    public init() {}

    /// The folders of the test that's running, in a suite that removes them.
    @TaskLocal public static var current: TemporaryFolders?

    /// The folders that go when the tests' process exits: the ones several
    /// tests share, and the ones made outside a suite that removes its
    /// folders, since nothing says when their test ends. A process that
    /// crashes or is killed leaves these behind.
    public static let forThisRun: TemporaryFolders = {
        atexit { TemporaryFolders.forThisRun.removeAll() }
        return TemporaryFolders()
    }()

    /// Where a folder that only the running test uses belongs.
    ///
    /// A folder that tests share mustn't go here, even when it's made inside
    /// a test: a task started there to build it inherits the test's set, and
    /// the folder would go when that test ends.
    public static var forThisTest: TemporaryFolders { current ?? forThisRun }

    public func add(_ path: String) {
        paths.withLock { $0.append(path) }
    }

    /// Removes every folder added so far, with whatever is in it.
    public func removeAll() {
        let removed = paths.withLock { paths in
            defer { paths = [] }
            return paths
        }
        for path in removed {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
