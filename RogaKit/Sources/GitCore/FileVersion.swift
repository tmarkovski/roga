/// One version of a file in its history: a commit that changed the file, and
/// what it changed, as `git log --follow` lists them.
public struct FileVersion: Sendable, Hashable {
    public var commit: ObjectID
    /// The file as the commit changed it: its path in the commit, the path it
    /// had before, when the commit renamed it, and the lines it added and
    /// removed.
    public var file: DiffFile

    public init(commit: ObjectID, file: DiffFile) {
        self.commit = commit
        self.file = file
    }
}
