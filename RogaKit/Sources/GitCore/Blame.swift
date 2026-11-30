/// What `git blame` says about a commit that some lines of a file came from.
public struct BlameCommit: Sendable, Hashable {
    /// The commit, or nil for lines nobody has committed yet.
    public var id: ObjectID?
    public var author: String
    public var authorEmail: String
    /// When the commit was written, in seconds since 1970.
    public var authorTime: Int64
    /// The commit's subject.
    public var summary: String
    /// Where the lines were before the commit: its parent and the file's path
    /// there, or nil when the commit added them, or git stopped looking there.
    public var previous: Previous?
    /// Whether git stopped at this commit rather than finding where its lines
    /// came from, because it has no parents or is where the blame was told to
    /// stop.
    public var isBoundary: Bool

    public struct Previous: Sendable, Hashable {
        public var commit: ObjectID
        public var path: String

        public init(commit: ObjectID, path: String) {
            self.commit = commit
            self.path = path
        }
    }

    public init(
        id: ObjectID?,
        author: String = "",
        authorEmail: String = "",
        authorTime: Int64 = 0,
        summary: String = "",
        previous: Previous? = nil,
        isBoundary: Bool = false
    ) {
        self.id = id
        self.author = author
        self.authorEmail = authorEmail
        self.authorTime = authorTime
        self.summary = summary
        self.previous = previous
        self.isBoundary = isBoundary
    }
}

/// Lines of a file that came from one commit, one after another.
public struct BlameRange: Sendable, Hashable {
    /// The commit, or nil for lines nobody has committed yet.
    public var commit: ObjectID?
    /// The first of the lines in the file that was blamed, counting from 1.
    public var line: Int
    public var count: Int
    /// Where the first line was in the commit, counting from 1.
    public var sourceLine: Int
    /// The file's path in the commit.
    public var path: String

    public init(commit: ObjectID?, line: Int, count: Int, sourceLine: Int, path: String) {
        self.commit = commit
        self.line = line
        self.count = count
        self.sourceLine = sourceLine
        self.path = path
    }

    /// The lines, counting from 1.
    public var lines: Range<Int> { line..<line + count }
}

/// Reads what `git blame --incremental` prints, a line at a time.
///
/// git prints each range of lines as soon as it knows where they came from:
/// a line with the commit's ID, where the lines were in it, where they are in
/// the file and how many there are. The first time a commit comes up, lines
/// that describe it follow, such as `author` and `summary`. A `filename` line
/// always ends the range. Lines nobody has committed have an ID of zeros.
public struct BlameParser: Sendable {
    public static let arguments = ["blame", "--incremental"]

    /// The commits read so far, by their ID, and the uncommitted lines'
    /// under nil.
    public private(set) var commits: [ObjectID?: BlameCommit] = [:]
    /// The range being read, until its `filename` line.
    private var range: BlameRange?
    private var commit: BlameCommit?

    public init() {}

    /// Reads one line, without the newline that ends it, and returns a range
    /// once its last line has been read.
    public mutating func read(_ line: ArraySlice<UInt8>) throws(ParseError) -> BlameRange? {
        guard !line.isEmpty else { return nil }
        let space = line.firstIndex(of: UInt8(ascii: " ")) ?? line.endIndex
        let key = line[..<space]
        let value = space < line.endIndex ? line[(space + 1)...] : []
        guard var range else {
            try start(key: key, numbers: value)
            return nil
        }
        switch String(decoding: key, as: UTF8.self) {
        case "author": commit?.author = Self.text(value)
        case "author-mail":
            // It's in angle brackets.
            var email = value
            if email.first == UInt8(ascii: "<") { email = email.dropFirst() }
            if email.last == UInt8(ascii: ">") { email = email.dropLast() }
            commit?.authorEmail = Self.text(email)
        case "author-time": commit?.authorTime = Int64(Self.text(value)) ?? 0
        case "summary": commit?.summary = Self.text(value)
        case "boundary": commit?.isBoundary = true
        case "previous":
            let parts = value.split(separator: UInt8(ascii: " "), maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let id = ObjectID(hexDigits: parts[0]) {
                commit?.previous = BlameCommit.Previous(commit: id, path: Self.text(parts[1]))
            }
        case "filename":
            range.path = Self.text(value)
            if let commit, commits[range.commit] == nil { commits[range.commit] = commit }
            self.range = nil
            self.commit = nil
            return range
        default:
            // The committer's lines, and any git adds later.
            break
        }
        self.range = range
        return nil
    }

    /// Reads the line that starts a range: the commit's ID, then where the
    /// lines were in it, where they are now and how many there are.
    private mutating func start(key: ArraySlice<UInt8>, numbers: ArraySlice<UInt8>) throws(ParseError) {
        let parts = numbers.split(separator: UInt8(ascii: " "))
        guard let id = ObjectID(hexDigits: key), parts.count == 3,
              let source = Int(Self.text(parts[0])), let line = Int(Self.text(parts[1])), let count = Int(Self.text(parts[2]))
        else {
            throw ParseError("git blame printed an unexpected line: \(Self.text(key + [UInt8(ascii: " ")] + numbers).debugDescription)")
        }
        let commit: ObjectID? = key.allSatisfy { $0 == UInt8(ascii: "0") } ? nil : id
        range = BlameRange(commit: commit, line: line, count: count, sourceLine: source, path: "")
        // Only a commit's first range describes it.
        self.commit = commits[commit] == nil ? BlameCommit(id: commit) : nil
    }

    private static func text(_ bytes: some Collection<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }
}
