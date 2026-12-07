import GitCore
import IconUI
import SwiftUI

/// Shows what's selected in history or the refs panel (decision 56): a commit, with
/// its message, who wrote it and when, its parents and the files it changed;
/// several commits as one diff; a branch since it left the main branch; what a
/// stash holds; or where one of the worktree's submodules stands (decision 75).
struct CommitPanel: View {
    let model: RepositoryModel
    @FocusState private var isFocused: Bool

    private var commit: SelectedCommit { model.selectedCommit }
    private var fileList: FileListModel { commit.fileList }

    /// Whether there are files to list, or will be once they're read.
    private var hasFiles: Bool {
        switch commit.subject {
        case nil, .scattered, .submodule: false
        case .commit, .comparison, .stash: true
        }
    }

    var body: some View {
        Panel {
            if fileList.isFilterShown {
                FileFilterField(list: fileList) {
                    isFocused = true
                    commit.selectFile(by: 1)
                } selectFirstFile: {
                    isFocused = true
                    commit.selectFirstFile()
                } close: {
                    closeFilter()
                }
            } else {
                // The hash gives way first in a narrow panel, because the button
                // still copies it.
                ViewThatFits(in: .horizontal) {
                    title(showingHash: true)
                    title(showingHash: false)
                }
            }
        } trailing: {
            if let swapped = commit.comparison?.swapped {
                Button(model.words.swap, icon: .swap) {
                    model.compare(swapped)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon)
                .help(model.words.swap)
            }
            // Putting a stash back is usually what comes next, so it's orange.
            // Keeping it in the list too is in its menu (decision 81).
            if let stash = commit.stash {
                Button("Pop Stash") { model.putBack(stash) }
                    .buttonStyle(.diffHeader(isNext: true))
                    .disabled(model.branch.isBusy)
                    .help("Put the changes back and delete the stash")
            }
            FileListCommands(list: fileList, closeFilter: closeFilter)
                .disabled(!hasFiles)
        } content: {
            switch commit.subject {
            case nil:
                note(model.isJJWorkspace ? "Select a change to view its diff." : "Select a commit to view its changes.")
            case .scattered(let count):
                note("To see a combined diff, select consecutive \(model.words.commits). To compare two \(model.words.commits), select just those two.")
            case .submodule(let submodule):
                ScrollView {
                    SubmoduleSummary(submodule: submodule)
                }
            case .commit, .comparison, .stash:
                if let problem = commit.problem {
                    note(problem)
                } else if let info = commit.info {
                    ScrollViewReader { scroller in
                        ScrollView {
                            CommitDetails(info: info, commit: commit, model: model) { file, group in
                                isFocused = true
                                commit.select(file, in: group)
                            } toggleFolder: { path, group in
                                isFocused = true
                                fileList.toggleFolder(path, in: group)
                            }
                        }
                        // Each commit starts at the top of its message.
                        .id(commit.subject)
                        .focusable()
                        .focused($isFocused)
                        .focusEffectDisabled()
                        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                            commit.selectFile(by: press.key == .downArrow ? 1 : -1)
                            return .handled
                        }
                        .onChange(of: commit.fileSteps) {
                            if let path = commit.selectedFile.file?.path {
                                scroller.scrollTo(FileRow.ID(group: commit.selectedFile.group, path: path))
                            }
                        }
                        .onChange(of: fileList.layout) {
                            revealSelectedFile(scroller)
                        }
                        .onChange(of: fileList.filter) {
                            if fileList.filter.isEmpty {
                                revealSelectedFile(scroller)
                            } else {
                                scroller.scrollOnceLaidOut(to: FileRows.top, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
    }

    private func title(showingHash: Bool) -> some View {
        HStack(spacing: 4) {
            Text(titleText)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .padding(.leading, 4)
            if let detail = titleDetail, showingHash {
                Text(detail)
                    .font(.system(size: 12, design: commit.id != nil ? .monospaced : .default))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 4)
                    .help(titleDetailHelp ?? "")
            }
            if commit.hashToCopy != nil {
                Button(model.words.copyHash, icon: .copy) {
                    commit.copyHash()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon)
                .help("\(model.words.copyHash) (\(RepositoryCommands.copyHashShortcut.symbols))")
            }
        }
    }

    /// What the header says the panel shows.
    private var titleText: String {
        switch commit.subject {
        case nil, .commit: model.isJJWorkspace ? "Change" : "Commit"
        case .stash: "Stash"
        case .submodule: "Submodule"
        case .scattered(let count): "\(count.formatted()) \(model.words.commitsTitle)"
        case .comparison(let comparison):
            switch comparison.kind {
            case .run(let count, _): "\(count.formatted()) \(model.words.commitsTitle)"
            case .pair: "Compare"
            case .branch(let name, _, _, _): Ref.shortName(name)
            }
        }
    }

    /// What comes after the title in gray, which gives way first.
    private var titleDetail: String? {
        switch commit.subject {
        case .commit(let id): model.shortName(of: id)
        case .stash(let stash): stash.name
        case .submodule(let submodule): submodule.path
        case .comparison(let comparison):
            switch comparison.kind {
            case .run: nil
            case .pair: comparison.from.map { "\($0.hex.prefix(8)) → \(comparison.to.hex.prefix(8))" }
            case .branch(_, let against, _, _): "since " + Ref.shortName(against)
            }
        case nil, .scattered: nil
        }
    }

    /// The full hashes behind the short ones in `titleDetail`, for its tooltip.
    private var titleDetailHelp: String? {
        switch commit.subject {
        case .commit(let id): model.isJJWorkspace ? "Commit ID \(id.hex)" : id.hex
        case .comparison(let comparison):
            switch comparison.kind {
            case .pair: comparison.from.map { "\($0.hex) → \(comparison.to.hex)" }
            case .run, .branch: nil
            }
        case nil, .stash, .submodule, .scattered: nil
        }
    }

    private func closeFilter() {
        fileList.closeFilter()
        isFocused = true
    }

    /// Brings the selected file's row into view, opening its folders, because a
    /// filter can select a file in a closed one.
    private func revealSelectedFile(_ scroller: ScrollViewProxy) {
        guard let path = commit.selectedFile.file?.path else { return }
        let group = commit.selectedFile.group
        fileList.reveal(path, in: group)
        scroller.scrollOnceLaidOut(to: FileRow.ID(group: group, path: path))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What the panel says about what's selected, and its files.
private struct CommitDetails: View {
    let info: CommitInfo
    let commit: SelectedCommit
    let model: RepositoryModel
    let select: (DiffFile, WorktreeChanges.Group?) -> Void
    let toggleFolder: (String, WorktreeChanges.Group?) -> Void
    /// It's one setting for every commit, so that moving through history with a
    /// long message out of the way keeps it out of the way.
    @AppStorage(CommitPanelSettings.collapsesBody) private var collapsesBody = false

    private var fileList: FileListModel { commit.fileList }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A filter's matches go at the top, because a long message could
            // otherwise leave them out of sight.
            if fileList.filter.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    about
                }
                .font(.system(size: 13))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
            }
            switch commit.files {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .padding(14)
                    .frame(maxWidth: .infinity)
            case .failed(let message):
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(14)
            case .loaded(let groups):
                if commit.stash != nil || groups.contains(where: { $0.group == .conflicted }) {
                    groupedFiles(groups)
                } else {
                    let files = groups.first?.files ?? []
                    let rows = fileList.rows(of: files)
                    if rows.isEmpty, !fileList.filter.isEmpty {
                        NoMatchingFiles(filter: fileList.filter)
                    } else {
                        FilesSummary(files: fileList.matching(files), total: files.count, isMerge: commit.id != nil && info.parents.count > 1)
                            .id(FileRows.top)
                    }
                    FileRows(list: fileList, rows: rows, selectedFile: commit.selectedFile, select: { select($0, nil) }, toggleFolder: { toggleFolder($0, nil) })
                        .padding(.bottom, 6)
                }
            }
        }
    }

    /// What's said above the files, which depends on what's selected.
    @ViewBuilder private var about: some View {
        switch commit.subject {
        case .stash(let stash):
            Text(stash.title.isEmpty ? "This stash has no message." : stash.title)
                .fontWeight(.semibold)
                .textSelection(.enabled)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                if let branch = stash.branch {
                    GridRow {
                        DetailLabel(title: "Branch")
                        Text(branch)
                    }
                }
                if let base = commit.stashBase {
                    GridRow {
                        DetailLabel(title: "Made on")
                        CommitLink(id: base, isInHistory: model.hasCommit(base), help: "Select the commit in history") {
                            model.select(commit: base)
                        }
                    }
                }
                GridRow {
                    DetailLabel(title: "Date")
                    Text(date(info.author.time))
                }
            }
            .font(.system(size: 12))
        case .comparison(let comparison):
            ComparisonSummary(comparison: comparison, info: info, fromInfo: commit.fromInfo, model: model)
        case .commit(let id):
            message
            details
            if let note = model.conflictNote(for: id) {
                JJConflictNoteView(note: note, model: model)
            }
        case .scattered, .submodule, nil:
            message
            details
        }
    }

    private func date(_ time: Int64) -> String {
        Date(timeIntervalSince1970: TimeInterval(time)).formatted(date: .abbreviated, time: .shortened)
    }

    /// A stash's files, under the headings uncommitted changes would have, without
    /// their buttons, since a stash can't be changed from here, or a
    /// conflicted jj change's, under Conflicts and Changes (decision 145).
    @ViewBuilder private func groupedFiles(_ groups: [SelectedCommit.FileGroup]) -> some View {
        let shown = groups.filter { !fileList.rows(of: $0.files, in: $0.group).isEmpty }
        if shown.isEmpty {
            if fileList.filter.isEmpty {
                Text(commit.stash != nil ? "This stash has no files." : "This change has no files.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                NoMatchingFiles(filter: fileList.filter)
            }
        }
        Color.clear.frame(height: 0).id(FileRows.top)
        ForEach(shown, id: \.group) { group in
            GroupHeading(title: groupTitle(group.group), files: fileList.matching(group.files, in: group.group))
            FileRows(
                list: fileList,
                rows: fileList.rows(of: group.files, in: group.group),
                selectedFile: commit.selectedFile,
                select: { select($0, group.group) },
                toggleFolder: { toggleFolder($0, group.group) }
            )
        }
        Color.clear.frame(height: 6)
    }

    /// A heading over some of the files: a stash's part, or a conflicted
    /// jj change's conflicts and its other changes.
    private func groupTitle(_ group: WorktreeChanges.Group?) -> String {
        guard let group else { return "Changes" }
        return model.isJJWorkspace ? group.jjTitle : group.title
    }

    @ViewBuilder private var message: some View {
        if info.subject.isEmpty {
            Text(model.noMessage)
                .foregroundStyle(.secondary)
        } else if info.body.isEmpty {
            Text(info.subject)
                .fontWeight(.semibold)
                .textSelection(.enabled)
        } else {
            CollapsibleSubject(subject: info.subject, isCollapsed: $collapsesBody)
            if !collapsesBody {
                Text(info.body)
                    .textSelection(.enabled)
            }
        }
    }

    /// Who wrote the commit and when, its signature and its parents, each
    /// value starting in the same column after the gray labels. The parents
    /// sit a little apart, as they did under the people.
    private var details: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow {
                DetailLabel(title: "Author")
                signature(info.author)
            }
            if info.committer != info.author {
                GridRow {
                    DetailLabel(title: "Committer")
                    signature(info.committer)
                }
            }
            // Only for a commit with a signature, and only the one the panel
            // shows, since checking runs gpg or ssh-keygen (decision 104).
            if let format = info.signatureFormat {
                GridRow {
                    DetailLabel(title: "Signature")
                    SignatureLine(commit: info.id, format: format, email: info.committer.email, session: model.session)
                }
            }
            if !info.parents.isEmpty {
                GridRow {
                    DetailLabel(title: info.parents.count == 1 ? "Parent" : "Parents")
                        .padding(.top, 8)
                    HStack(spacing: 8) {
                        ForEach(info.parents, id: \.self) { parent in
                            CommitLink(id: parent, title: model.shortName(of: parent), isInHistory: model.hasCommit(parent), help: "Select the parent in history") {
                                model.select(commit: parent)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
        .font(.system(size: 12))
    }

    private func signature(_ signature: Signature) -> some View {
        let email = signature.email.isEmpty ? "" : " <\(signature.email)>"
        let details = Text("\(email)  \(date(signature.time))").foregroundStyle(.secondary)
        return Text("\(signature.name)\(details)")
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

/// A gray label in the first column of the commit panel's details, which is
/// as wide as the longest of them.
private struct DetailLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .foregroundStyle(.secondary)
            .fixedSize()
    }
}

/// What the panel says about one of the worktree's submodules (decision 75):
/// its path, the commit that the worktree records for it, the commit that's
/// checked out and where that stands, and where it's from. The commits are the
/// submodule's own, which history doesn't have, so they're text to select
/// rather than links. It has no files to list, because the parent has none in
/// it, and the diff panel shows its commits and its own uncommitted files.
private struct SubmoduleSummary: View {
    let submodule: Submodule

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(submodule.path)
                .fontWeight(.semibold)
                .textSelection(.enabled)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text("Recorded").foregroundStyle(.secondary)
                    hash(submodule.recorded)
                }
                GridRow {
                    Text("Checked out").foregroundStyle(.secondary)
                    if let checkedOut = submodule.checkedOut {
                        if let standing = submodule.standing {
                            // Beside the hash when it fits there, and under
                            // it otherwise, on as many lines as it takes.
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    hash(checkedOut)
                                    Text(standing)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    hash(checkedOut)
                                    Text(standing)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        } else {
                            hash(checkedOut)
                        }
                    } else {
                        Text("Not checked out in this worktree")
                    }
                }
                GridRow {
                    Text("From").foregroundStyle(.secondary)
                    if let address = submodule.address {
                        Text(address)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(address)
                    } else {
                        Text("No URL in .gitmodules")
                    }
                }
            }
            .font(.system(size: 12))
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A commit's short hash, with all of it in the tooltip.
    private func hash(_ id: ObjectID) -> some View {
        Text(id.hex.prefix(8))
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .help(id.hex)
    }
}

/// What several commits shown as one diff are: a run of commits, two commits, or a
/// branch since it left another.
private struct ComparisonSummary: View {
    let comparison: SelectedCommit.Comparison
    /// The commit compared to.
    let info: CommitInfo
    /// The commit compared from, for two commits.
    let fromInfo: CommitInfo?
    let model: RepositoryModel

    var body: some View {
        switch comparison.kind {
        case .run(let count, let oldest):
            HStack(spacing: 4) {
                Text("Combined diff for \(model.words.counted(count)), starting at")
                link(oldest)
                Text("to")
                link(comparison.to)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            Text(info.subject.isEmpty ? model.noMessage : info.subject)
                .fontWeight(.semibold)
                .lineLimit(2)
        case .pair:
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                if let from = comparison.from {
                    row("From", from, subject: fromInfo?.subject)
                }
                row("To", comparison.to, subject: info.subject)
            }
            .font(.system(size: 12))
        case .branch(_, let against, let count, let hasMore):
            let other = model.words.name(of: against)
            Group {
                if let base = comparison.from {
                    HStack(spacing: 4) {
                        Text(commits(count, hasMore: hasMore) + " since it left \(other) at")
                        link(base)
                    }
                } else {
                    Text("No common ancestor with \(other). Showing the full diff.")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            if count > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Latest").foregroundStyle(.secondary).font(.system(size: 12))
                    Text(info.subject.isEmpty ? model.noMessage : info.subject)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                }
            }
        }
    }

    private func commits(_ count: Int, hasMore: Bool) -> String {
        let words = model.words
        if count == 0 { return "No \(words.commits)" }
        if hasMore { return "More than \(count.formatted()) \(words.commits)" }
        return words.counted(count)
    }

    private func link(_ id: ObjectID) -> some View {
        CommitLink(id: id, title: model.shortName(of: id), isInHistory: model.hasCommit(id), help: "Select the \(model.words.commit) in history") {
            model.select(commit: id)
        }
        .foregroundStyle(.primary)
    }

    private func row(_ title: String, _ id: ObjectID, subject: String?) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            link(id)
            Text(subject ?? "")
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// The subject of a commit that has more to its message, which hides and shows
/// the rest. Clicking the subject does the same as the chevron after it, so
/// it's underlined while the pointer is over it. It can't be selected, because
/// selectable text shows the text cursor, which says the click would do nothing.
private struct CollapsibleSubject: View {
    let subject: String
    @Binding var isCollapsed: Bool
    @State private var isHovering = false
    @Environment(\.isJJWorkspace) private var isJJ

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            Button {
                isCollapsed.toggle()
            } label: {
                Text(subject)
                    .fontWeight(.semibold)
                    .underline(isHovering)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            Button {
                isCollapsed.toggle()
            } label: {
                Chevron(pointsDown: !isCollapsed)
            }
            .buttonStyle(.icon(size: 18))
            .offset(y: -1)
            .help(title)
            .accessibilityLabel(title)
        }
    }

    private var title: String {
        let message = RepositoryWords(isJJ: isJJ).messageTitle
        return isCollapsed ? "Show \(message)" : "Hide \(message)"
    }
}

/// A commit's short hash, or its change in a jj workspace, which selects
/// the commit in history.
private struct CommitLink: View {
    let id: ObjectID
    var title: String?
    let isInHistory: Bool
    let help: String
    let select: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            Text(title ?? String(id.hex.prefix(8)))
                .font(.system(size: 12, design: .monospaced))
                .underline(isHovering && isInHistory)
        }
        .buttonStyle(.plain)
        .disabled(!isInHistory)
        .onHover { isHovering = $0 }
        .pointerStyle(isInHistory ? .link : nil)
        .help(isInHistory ? help : "History doesn't have this commit")
    }
}

/// How many files changed, and how many lines, or how many of them a filter left.
private struct FilesSummary: View {
    let files: [DiffFile]
    /// How many files changed.
    let total: Int
    let isMerge: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
            if !files.isEmpty {
                LineCounts(added: files.reduce(0) { $0 + ($1.lines?.added ?? 0) }, removed: files.reduce(0) { $0 + ($1.lines?.removed ?? 0) })
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var title: String {
        let count = if files.count < total {
            "\(files.count.formatted()) of \(total.formatted()) files"
        } else if files.isEmpty {
            "No files changed"
        } else {
            files.count == 1 ? "1 file changed" : "\(files.count.formatted()) files changed"
        }
        return isMerge ? count + " compared with the first parent" : count
    }
}

/// A heading over one part of a stash: its title, how many files it has and how
/// many lines they change, or as many as a filter left.
private struct GroupHeading: View {
    let title: String
    let files: [DiffFile]

    var body: some View {
        let lines = files.compactMap(\.lines)
        let added = lines.reduce(0) { $0 + $1.added }
        let removed = lines.reduce(0) { $0 + $1.removed }
        HStack(spacing: 8) {
            Text(title)
                .fontWeight(.medium)
            Text(files.count, format: .number)
                .foregroundStyle(.secondary)
            if added + removed > 0 {
                LineCounts(added: added, removed: removed)
            }
        }
        .font(.system(size: 12))
        .frame(height: 20)
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The names of the settings that the panel and the Settings window share.
enum CommitPanelSettings {
    static let collapsesBody = "collapsesCommitBody"
}
