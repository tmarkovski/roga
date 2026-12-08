import Foundation
import GitCore
import Testing
@testable import CommitGraph

/// The commits jj won't rewrite, which are its immutable heads and their
/// ancestors, marked as history hands out its rows (decision 159).
struct AncestorSetTests {
    /// A commit's ID from a number.
    func id(_ number: Int) -> ObjectID {
        ObjectID(hex: String(format: "%040x", number + 1))!
    }

    /// 1 ← 2 ← 3 ← 5 on one line, and 2 ← 4 ← 6 on another.
    let parents: [Int: [Int]] = [1: [], 2: [1], 3: [2], 4: [2], 5: [3], 6: [4]]

    /// The numbers of the commits in the set, once every row has come, `step`
    /// rows at a time.
    func marked(from heads: [Int], step: Int = .max, sort: HistoryOrder.Sort = .topological) throws -> Set<Int> {
        let newer = parents.keys.sorted().map { number in
            CommitGraph.NewerCommit(id: id(number), parents: parents[number]!.map(id), commitTime: Int64(number))
        }
        let graph = try CommitGraph(format: .sha1).adding(newer)
        var order = try HistoryOrder(graph: graph, tips: [5, 6].map { graph.position(of: id($0))! }, sort: sort)
        var set = AncestorSet(heads.map { graph.position(of: id($0))! }, count: graph.count)
        while !order.isFinished {
            try set.append(try order.next(step), in: graph)
        }
        return Set(parents.keys.filter { set.contains(graph.position(of: id($0))!) })
    }

    @Test func holdsTheHeadsAndTheirAncestors() throws {
        #expect(try marked(from: [3]) == [1, 2, 3])
        #expect(try marked(from: [6]) == [1, 2, 4, 6])
        #expect(try marked(from: [3, 4]) == [1, 2, 3, 4])
    }

    @Test func doesntDependOnHowManyRowsComeAtOnce() throws {
        for step in 1...3 {
            for sort in [HistoryOrder.Sort.topological, .date] {
                #expect(try marked(from: [3], step: step, sort: sort) == [1, 2, 3])
            }
        }
    }

    @Test func withoutHeadsHoldsNothing() throws {
        #expect(try marked(from: []).isEmpty)
        #expect(AncestorSet().isEmpty)
        #expect(!AncestorSet().contains(0))
        #expect(!AncestorSet([0], count: 1).isEmpty)
    }
}
