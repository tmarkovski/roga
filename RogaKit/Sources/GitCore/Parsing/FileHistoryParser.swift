/// Reads what `git log --follow` prints for one file with `arguments`: each
/// commit that changed the file, newest first, and what it changed in it.
///
/// Each commit starts with a byte 1 and its full ID, ending in a NUL byte and a
/// newline. Then comes what `git diff-tree --raw --numstat -z` would print for
/// it, which `RawDiffParser` reads. git prints nothing after a merge's ID,
/// since it doesn't compare a merge with its parents unless it's asked to, and
/// the commits that the merge brought in are listed on their own.
public enum FileHistoryParser {
    public static let arguments = ["--follow", "--no-abbrev", "--format=%x01%H"] + RawDiffParser.arguments

    public static func parse(_ output: [UInt8]) throws(ParseError) -> [FileVersion] {
        var versions: [FileVersion] = []
        // A commit's ID is a field of its own that starts with the byte 1, which
        // a path could too, but only one that's also an ID's worth of digits.
        var commit: ObjectID?
        var record: [UInt8] = []

        func finish() throws(ParseError) {
            defer { record = [] }
            guard let commit else { return }
            // The newline after the ID starts the commit's first field.
            if record.first == UInt8(ascii: "\n") { record.removeFirst() }
            guard !record.isEmpty else { return }
            let files = try RawDiffParser.parse(record)
            // --follow keeps to one path, which is a file of two when it's
            // a rename.
            guard let file = files.first else { return }
            versions.append(FileVersion(commit: commit, file: file))
        }

        var start = output.startIndex
        while start < output.endIndex {
            let end = output[start...].firstIndex(of: 0) ?? output.endIndex
            let field = output[start..<end]
            if field.first == 1, let id = ObjectID(hexDigits: field.dropFirst()) {
                try finish()
                commit = id
            } else {
                guard commit != nil else {
                    throw ParseError("git log printed something before the first commit: \(String(decoding: field, as: UTF8.self).debugDescription)")
                }
                record.append(contentsOf: field)
                record.append(0)
            }
            start = end == output.endIndex ? end : end + 1
        }
        try finish()
        return versions
    }
}
