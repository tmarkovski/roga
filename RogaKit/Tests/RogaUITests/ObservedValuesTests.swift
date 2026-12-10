import Observation
import Testing
@testable import RogaUI

/// What stands in for `Observations` on macOS 15: the value now, the value
/// after each change, and a loop that ends when its task is cancelled.
@Suite(.timeLimit(.minutes(1)))
struct ObservedValuesTests {
    @Observable final class Counter {
        var count = 0
    }

    @Test func givesTheValueNowAndAfterEachChange() async {
        let counter = Counter()
        var values = observedValues { counter.count }.makeAsyncIterator()
        #expect(await values.next() == 0)
        counter.count = 1
        #expect(await values.next() == 1)
    }

    @Test func changesMadeTogetherCountAsOne() async {
        let counter = Counter()
        var values = observedValues { counter.count }.makeAsyncIterator()
        #expect(await values.next() == 0)
        counter.count = 1
        counter.count = 2
        #expect(await values.next() == 2)
    }

    /// It ends, rather than waiting for a change that never comes, which the
    /// time limit would catch.
    @Test func aCancelledLoopEnds() async {
        let counter = Counter()
        let loop = Task {
            for await _ in observedValues({ counter.count }) {}
        }
        await Task.yield()
        loop.cancel()
        await loop.value
    }
}
