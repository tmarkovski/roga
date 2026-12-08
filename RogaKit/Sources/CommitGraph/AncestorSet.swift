/// Some commits and every ancestor of theirs that history shows, worked out
/// as history hands out its rows, such as the changes jj won't rewrite, which
/// are its immutable heads and their ancestors (decision 159).
///
/// Rows come children first, so by the time a row comes, every child it has
/// in history has already come and passed the mark on to it. That takes one
/// look at each marked row's parents, with no walk of its own.
public struct AncestorSet: Sendable, Hashable {
    public typealias Position = CommitGraph.Position

    /// One bit for each commit in the graph, set when it's in the set.
    private var bits: [UInt64]

    /// An empty set, which nothing joins.
    public init() {
        bits = []
    }

    /// A set that starts with `commits`, in a graph of `count` commits. Their
    /// ancestors join it as their rows come.
    public init(_ commits: [Position], count: Int) {
        guard !commits.isEmpty else {
            bits = []
            return
        }
        bits = Array(repeating: 0, count: (count + 63) / 64)
        for commit in commits { insert(commit) }
    }

    public var isEmpty: Bool {
        !bits.contains { $0 != 0 }
    }

    public func contains(_ position: Position) -> Bool {
        let word = Int(position / 64)
        return word < bits.count && bits[word] & (1 << (position % 64)) != 0
    }

    /// Passes the mark on from each of `rows` in the set to its parents. The
    /// rows have to come in history's order, after every row before them.
    public mutating func append(_ rows: some Sequence<Position>, in graph: CommitGraph) throws(CommitGraphError) {
        guard !bits.isEmpty else { return }
        for row in rows where contains(row) {
            var index = 0
            while let parent = try graph.parent(of: row, at: index) {
                insert(parent)
                index += 1
            }
        }
    }

    private mutating func insert(_ position: Position) {
        let word = Int(position / 64)
        guard word < bits.count else { return }
        bits[word] |= 1 << (position % 64)
    }
}
