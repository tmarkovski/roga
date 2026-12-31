import AppKit
import Foundation
import GitCore
import GitRunner
import IconUI
import MenuUI
import RepositoryEngine
import SwiftUI

/// What a window shows, which SwiftUI saves with the window. Each window has
/// an ID of its own, so that opening a worktree in a new window opens one
/// even when another window shows that worktree.
public struct WorkspaceWindow: Codable, Hashable, Sendable {
    public var id = UUID()
    public var selection: WorktreeSelection?
    /// Whether the window shows one repository with no sidebar, as
    /// `roga --standalone` asks for (decision 169).
    public var isStandalone = false

    public init(selection: WorktreeSelection? = nil, isStandalone: Bool = false) {
        self.selection = selection
        self.isStandalone = isStandalone
    }

    private enum CodingKeys: String, CodingKey {
        case id, selection, isStandalone
    }

    /// Windows saved before standalone windows existed have no
    /// `isStandalone`, and come back as main windows.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        selection = try container.decodeIfPresent(WorktreeSelection.self, forKey: .selection)
        isStandalone = try container.decodeIfPresent(Bool.self, forKey: .isStandalone) ?? false
    }
}

/// Showing a worktree is looking at it, so this tells the agent monitor that
/// what finished there has been seen: when it's selected, when an agent
/// finishes in it while the window is in front, and when the window comes to
/// the front.
///
/// It's a view of its own, which draws nothing, because watching for an agent
/// finishing reads the marks: only this view updates each time a mark changes
/// anywhere, rather than the whole window.
///
/// It also says which worktree's agents this window saw finish, since the
/// sidebar's Agents section keeps that worktree's row, with a check, until
/// the window shows another (decision 210). Without it, the row would go
/// from under the click that selected it.
private struct AgentMarksSeen: View {
    let monitor: AgentMonitor
    let list: RepositoryList
    /// The folder of the worktree the window shows.
    let worktree: String?
    /// The folder of the worktree whose agents this window saw finish, while
    /// it still shows it.
    @Binding var seenHere: String?
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: worktree, initial: true) { _, worktree in
                // Before the look that takes the dot away.
                let sees = worktree.map { monitor.hasUnseenFinished(inWorktree: $0, in: list) } ?? false
                seenHere = sees ? worktree : nil
                monitor.selected(worktree: worktree)
            }
            .onChange(of: shownState) { look() }
            .onChange(of: appearsActive) { look() }
    }

    /// Sees what finished in the worktree, while the window is in front.
    private func look() {
        if appearsActive, let worktree, shownState == .finished { seenHere = worktree }
        monitor.showing(worktree: worktree, appearsActive: appearsActive, in: list)
    }

    /// What agents are doing in the worktree.
    private var shownState: AgentSummary.State? {
        guard let worktree else { return nil }
        return monitor.summary(forWorktree: worktree, in: list)?.state
    }
}

/// Hands on to the model of the worktree a window shows what changed on disk,
/// which the list of repositories hears from the repository's session. It's a
/// view of its own, so that a change to another of the repository's worktrees
/// updates nothing else in the window. A model that isn't showing hears
/// nothing, and looks for itself when it shows again.
private struct DiskChangesSeen: View {
    let repository: ListedRepository
    /// The folder of the worktree the window shows.
    let worktree: String
    let model: RepositoryModel

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: repository.refsChange) { _, change in
                model.refsChangedOnDisk(asNewAs: change)
            }
            .onChange(of: repository.fileChanges[worktree]) { _, change in
                if let change { model.filesChangedOnDisk(asNewAs: change) }
            }
    }
}

/// Hands the model of the worktree a window shows what's going on in all of
/// its repository's worktrees, for their rows in history (decisions 176 and
/// 202). It's a view of its own, as `AgentMarksSeen` is, so that what agents
/// say and the files they change update nothing else in the window.
private struct LiveWorktreesSeen: View {
    let repository: ListedRepository
    /// The folder of the worktree the window shows.
    let shown: String
    let model: RepositoryModel
    let monitor: AgentMonitor
    let list: RepositoryList
    /// Whether the rows show what agents are doing, as the sidebar does.
    var marks = AgentMarksSetting()

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: worktrees, initial: true) { _, worktrees in
                model.show(liveWorktrees: worktrees)
            }
    }

    /// Every worktree with files, in the order git lists them.
    private var worktrees: [LiveWorktree] {
        WorktreeMenu.facts(of: repository, shown: shown, model: model, agents: marks.monitor(monitor), in: list)
            .filter { !$0.worktree.isBare }
            .enumerated()
            .filter { !$0.element.worktree.isPrunable }
            .map { index, facts in
                LiveWorktree(
                    facts: facts,
                    stagedFiles: repository.stagedFiles[facts.worktree.path] ?? 0,
                    agent: BranchBar.agentLine(worktree: facts.worktree, monitor: monitor, marks: marks, list: list),
                    index: index
                )
            }
    }
}

/// The contents of a Roga window: the sidebar, and the worktree selected in
/// it.
public struct WorkspaceView: View {
    @Binding var window: WorkspaceWindow?
    @Environment(GitProvider.self) private var gitProvider
    @Environment(RepositoryList.self) private var list
    @Environment(AgentProvider.self) private var agents
    @Environment(AgentMonitor.self) private var agentMonitor
    /// Setup, which takes the window over the first time Roga runs.
    @Environment(SetupModel.self) private var setup
    @State private var recent = RecentWorktrees()
    @State private var sidebarVisibility = SidebarVisibility()
    @AppStorage(SidebarWidth.key) private var sidebarWidth = SidebarWidth.initial
    /// How much room the panels under history take in this window.
    @SceneStorage("lowerPanelSize") private var lowerPanelSize = LowerPanelSize.regular
    /// Whether the window is in full screen, where the title row keeps no room
    /// for the traffic lights, since they slide down with the menu bar.
    @State private var isFullScreen = false
    /// Where the middle's part of the title row starts, from the window's
    /// leading edge, which moves as the sidebar shows or hides.
    @State private var titleRowMinX: CGFloat = 0
    /// Whether the middle of the window has room for the files and the diff
    /// beside history (decision 175).
    @State private var fitsPanelsBeside = false
    /// The same for blame, which needs more room.
    @State private var fitsBlameBeside = false
    @State private var showsSettings = false
    /// The sidebar row whose popover for a new worktree is open (decision 82).
    @State private var newWorktreeRow: WorktreeSelection?
    /// Whether Clone Repository… asked the sidebar for Add Repositories' clone
    /// form (decision 113).
    @State private var asksToClone = false
    /// The folder of the worktree whose agents this window saw finish, which
    /// keeps its row in the sidebar's Agents section while the window still
    /// shows it.
    @State private var seenHere: String?
    /// The new worktree asked for from a worktree's row in history, the menu on
    /// the repository's name or the menu bar, until it has a name (decision
    /// 176).
    @State private var newWorktree: NewWorktreeRequest?
    /// Deleting a worktree, and finding a worktree's missing folder, from its
    /// row in history. The sidebar has its own for its rows' menus.
    @State private var deletions = WorktreeDeletionModel()
    @State private var repairs = WorktreeRepairModel()
    /// The terminal that the menus of worktrees' rows name.
    @AppStorage(TerminalApp.key) private var terminal = TerminalApp.terminal
    @Environment(\.openWindow) private var openWindow
    /// Which window `openSettings` shows Settings on, which keeps it equal from
    /// one update of the window to the next.
    @State private var settingsWindow = UUID()
    /// Settings asked for with no Roga window in front, which a new window shows.
    @Environment(SettingsRequest.self) private var settingsRequest: SettingsRequest?
    /// Whether the dialog for Report an Issue… shows on this window (decision 94).
    @State private var showsIssueReport = false
    /// Report an Issue… chosen with no Roga window in front, which a new window
    /// shows.
    @Environment(IssueReportRequest.self) private var issueReportRequest: IssueReportRequest?
    @Environment(\.openURL) private var openURL
    /// Folders asked for from outside Roga, such as by `roga` in a terminal
    /// (decision 169).
    @Environment(FolderRequests.self) private var folderRequests: FolderRequests?
    /// The folder this window took from them and is finding the worktree of.
    @State private var folderRequest: FolderRequests.Request?
    /// The NSWindow the view is in, for bringing it to the front once it shows
    /// the folder asked for.
    @State private var hostWindow = HostWindow()
    /// Whether the window is among the ones `folderRequests` sends folders to.
    @State private var takesFolderRequests = false
    /// Why a standalone window couldn't open the folder it was asked for.
    @State private var standaloneFailure: StandaloneFailure?

    public init(window: Binding<WorkspaceWindow?>) {
        _window = window
    }

    private var selection: Binding<WorktreeSelection?> {
        Binding {
            window?.selection
        } set: { selection in
            handOver(to: selection)
            var changed = window ?? WorkspaceWindow()
            changed.selection = selection
            window = changed
        }
    }

    /// Has the worktree about to show start from the history on screen, when
    /// it's another of the same repository's, so that the graph stays still as
    /// the window goes from one to the other (decision 176).
    private func handOver(to selection: WorktreeSelection?) {
        guard let selection, let shown = window?.selection, selection != shown, selection.repository == shown.repository,
              let model = shownModel, let repository = list.repository(at: shown.repository), case .open(let session) = repository.state,
              repository.worktrees.contains(where: { $0.path == selection.worktree })
        else { return }
        self.model(for: selection, session: session).takeHistory(from: model)
    }

    public var body: some View {
        // On the window rather than the workspace, so that a folder asked
        // for while setup shows waits in this window for setup to end.
        takingFolderRequests(Group {
            // Setup fades out before the app fades in, since the two are
            // laid out differently and neither reads through the other.
            if setup.isShowing {
                SetupView(setup: setup)
                    .transition(SetupMotion.fade)
            } else {
                workspace
                    .transition(SetupMotion.fade)
            }
        })
        .frame(minWidth: 720, minHeight: 480)
        .background(WindowFitsScreen())
        // Roga's own traffic lights, in the title row's middle (decision 96).
        // Over setup too, so that they don't move when it ends.
        .overlay(alignment: .topLeading) {
            TitleRowCorner {
                TrafficLights(isFullScreen: $isFullScreen)
                    .padding(.leading, TitleBar.trafficLightsLeading)
            }
        }
        // On the window rather than the workspace, so that someone stuck in
        // setup, such as without a git that works, can report it too.
        .dialog {
            guard showsIssueReport else { return nil }
            return .issueReport(.current(git: gitProvider), open: { openURL($0) }, dismiss: { showsIssueReport = false })
        }
        .focusedSceneValue(\.showsIssueReport, $showsIssueReport)
        .onAppear {
            if issueReportRequest?.isPending == true {
                issueReportRequest?.isPending = false
                showsIssueReport = true
            }
        }
        .task(id: Connection(hasGit: gitProvider.git != nil, isSettingUp: setup.isShowing, usesAgents: agents.usesAgents)) {
            guard let git = gitProvider.git else { return }
            // The agents run with git's environment, and the monitor asks
            // Claude Code about its sessions once Roga has found it with
            // its hooks installed. Both belong to the app, so starting
            // them from another window does nothing. Setup needs both, to
            // find the agents and to install their hooks. With agents turned
            // off, nothing listens for their hooks (decision 89).
            agents.start(git: git)
            // Setup asks about the agents, so it needs them found even when
            // they were turned off.
            if setup.isShowing { agents.lookIfNotYet() }
            if agents.usesAgents || setup.isShowing {
                agentMonitor.start(agents: agents)
            } else {
                agentMonitor.stop()
            }
            // The repositories open with one git and keep it, so they wait
            // for setup, where someone may choose another.
            if !setup.isShowing {
                let requested = folderRequest.flatMap { list.listedRepositoryPath(holding: $0.folder) }
                await list.connect(git: git, showing: Set([window?.selection?.repository, requested].compactMap(\.self)))
            }
        }
    }

    /// Takes folders asked for from outside Roga that are sent to this
    /// window, and shows each one (decision 169).
    private func takingFolderRequests(_ content: some View) -> some View {
        content
            .onAppear { startTakingFolderRequests() }
            .onDisappear {
                takesFolderRequests = false
                if let id = window?.id { folderRequests?.windowDisappeared(id) }
            }
            .background {
                WindowReader { found in
                    hostWindow.window = found
                    if let id = window?.id { folderRequests?.window(id, is: found) }
                }
            }
            .onChange(of: folderRequests?.pending, initial: true) {
                if let id = window?.id, let request = folderRequests?.take(for: id) { take(request) }
            }
            .task(id: FolderRequestTurn(request: folderRequest, isConnected: list.isConnected)) {
                guard let request = folderRequest, list.isConnected else { return }
                await show(request)
            }
            // A standalone window keeps its repository open, which the sidebar
            // may not list, until it closes or shows another.
            .task(id: isStandalone ? window?.selection?.repository : nil) {
                guard isStandalone, let path = window?.selection?.repository else { return }
                list.hold(path)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3600))
                }
                list.release(path)
            }
    }

    /// Tells `folderRequests` about the window. A new window, which shows
    /// nothing yet, may take a folder that waits for one. It's called from
    /// the window's `onAppear` and the workspace's, whichever SwiftUI calls
    /// first, so that the workspace doesn't show the worktree selected last
    /// in a window that is about to show a folder.
    private func startTakingFolderRequests() {
        guard !takesFolderRequests, let folderRequests else { return }
        takesFolderRequests = true
        if window == nil { window = WorkspaceWindow() }
        guard let id = window?.id,
              let request = folderRequests.windowAppeared(id, window: hostWindow.window, isNew: window?.selection == nil, isStandalone: window?.isStandalone == true)
        else { return }
        take(request)
    }

    /// Starts showing a folder asked for from outside Roga. A standalone
    /// request turns the window into a standalone window, which only the
    /// window SwiftUI opened at launch, or one opened for the request, is
    /// sent.
    private func take(_ request: FolderRequests.Request) {
        if request.isStandalone, window?.isStandalone == false {
            // It shows nothing until it shows the folder, rather than the
            // worktree selected last.
            window?.isStandalone = true
            window?.selection = nil
            if let id = window?.id { folderRequests?.windowBecameStandalone(id) }
        }
        folderRequest = request
    }

    /// Brings the window to the front and shows the worktree a folder asked
    /// for from outside Roga is in, adding its repository to the sidebar if
    /// it isn't there. A folder git can't open is explained in a dialog, as
    /// File › Open… explains it, or in a standalone window itself.
    ///
    /// When it's cancelled, it leaves the request to the turn that replaced
    /// it. A window that takes a request as it appears starts its task twice,
    /// and SwiftUI cancels the first, which would otherwise report git's
    /// cancellation as a failure and clear the request the second one shows.
    private func show(_ request: FolderRequests.Request) async {
        let found: Result<WorktreeSelection, any Error>
        do {
            if request.isStandalone {
                found = .success(try await list.standaloneSelection(containing: request.folder))
            } else if let listed = list.worktree(containing: request.folder) {
                found = .success(listed)
            } else {
                found = .success(try await list.add(folder: request.folder))
            }
        } catch {
            found = .failure(error)
        }
        guard !Task.isCancelled else { return }
        folderRequest = nil
        if let window = hostWindow.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        switch found {
        case .success(let shown):
            selection.wrappedValue = shown
        case .failure(let error):
            if request.isStandalone {
                standaloneFailure = StandaloneFailure(folderName: (request.folder as NSString).lastPathComponent, message: error.dialogMessage)
                return
            }
            if window?.selection == nil { selection.wrappedValue = list.lastSelection }
            showAlert("Can't open this folder", error)
        }
    }

    /// What a standalone window says when git refused the folder.
    private struct StandaloneFailure {
        var folderName: String
        var message: String
    }

    private func closeWindow() {
        hostWindow.window?.performClose(nil)
    }

    /// When to look for the worktree of a folder asked for from outside Roga:
    /// once the window has taken one, and once the list can run git.
    private struct FolderRequestTurn: Hashable {
        var request: FolderRequests.Request?
        var isConnected: Bool
    }

    /// When to start what needs git: once there's a git, and again once
    /// setup is over.
    private struct Connection: Hashable {
        var hasGit: Bool
        var isSettingUp: Bool
        var usesAgents: Bool
    }

    /// The sidebar and the worktree selected in it, or in a standalone window,
    /// the worktree alone (decision 169).
    private var workspace: some View {
        tellingMenuBar(sidebarOrWorktree)
    }

    private var sidebarOrWorktree: some View {
        Group {
            if isStandalone {
                worktreeColumn
            } else {
                sidebarAndWorktree
            }
        }
        .dialog { deletions.dialog ?? repairs.dialog }
        .navigationTitle(title)
        .onAppear {
            startTakingFolderRequests()
            // A new window, or one macOS didn't restore, shows the worktree
            // selected last, unless it's about to show a folder asked for.
            if window?.selection == nil, folderRequest == nil, !isStandalone { selection.wrappedValue = list.lastSelection }
            if settingsRequest?.isPending == true {
                settingsRequest?.isPending = false
                showsSettings = true
            }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsSheet()
        }
        // What a standalone window shows changes neither, since the sidebar
        // doesn't list it.
        .onChange(of: window?.selection) { previous, selected in
            guard !isStandalone else { return }
            if let selected { list.lastSelection = selected }
            if let previous { list.keepShowing(previous) }
        }
        .background {
            AgentMarksSeen(monitor: agentMonitor, list: list, worktree: window?.selection?.worktree, seenHere: $seenHere)
        }
        .onChange(of: list.resolve(window?.selection)) { _, resolved in
            if resolved != window?.selection { selection.wrappedValue = resolved }
        }
        .onChange(of: shown?.0.deletionCount) {
            shownModel?.refsChanged()
        }
        .background {
            if let selected = window?.selection, let (repository, worktree) = shown, worktree != nil, let model = shownModel {
                DiskChangesSeen(repository: repository, worktree: selected.worktree, model: model)
                    .id(selected)
                LiveWorktreesSeen(repository: repository, shown: selected.worktree, model: model, monitor: agentMonitor, list: list)
                    .id(selected)
            }
        }
    }

    /// Gives the menu bar what its commands act on in this window.
    private func tellingMenuBar(_ content: some View) -> some View {
        content
            // Without these in a standalone window, Open… opens a new main
            // window, and Clone… and the sidebar's command are off.
            .focusedSceneValue(\.selection, focusedSelection)
            .focusedSceneValue(\.worktreeCommands, worktreeCommands)
            .focusedSceneValue(\.deleteSelectedWorktree, deleteShownWorktree)
            .focusedSceneValue(\.sidebarVisibility, focusedSidebarVisibility)
            .focusedSceneValue(\.asksToClone, focusedAsksToClone)
            .focusedSceneValue(\.showsSettings, $showsSettings)
            .environment(\.openSettings, openSettings)
            .focusedSceneValue(\.openSettings, openSettings)
    }

    /// The sidebar beside the worktree, with a line between them that drags
    /// to resize the sidebar. It's a column Roga draws itself, rather than
    /// macOS's split view, which macOS 26 floats as a
    /// panel of glass under the title bar, away from the traffic lights and
    /// the window's edges (decision 170).
    private var sidebarAndWorktree: some View {
        SidePanelColumns(
            isShown: sidebarVisibility.isShown,
            width: $sidebarWidth,
            minimumWidth: SidebarWidth.minimum,
            maximumWidth: SidebarWidth.maximum,
            minimumMainWidth: SidebarWidth.minimumBeside
        ) {
            worktreeColumn
        } side: {
            // The sidebar starts with its part of the title row, which the
            // traffic lights and the sidebar's button sit over.
            Sidebar(list: list, monitor: agentMonitor, selection: selection, showsSettings: $showsSettings, locate: locate, newWorktreeRow: $newWorktreeRow, createWorktree: createWorktree, asksToClone: $asksToClone, seenHere: seenHere)
                .background(Palette.sidebar)
        }
        // The sidebar and the line after it go up to the top of the window.
        .ignoresSafeArea(.container, edges: .top)
        // The button that hides the sidebar stays beside the traffic lights,
        // over both columns, whether the sidebar shows or not, so that it
        // doesn't move when it's clicked and nothing slides under it.
        .overlay(alignment: .topLeading) {
            TitleRowCorner {
                SidebarToggle(visibility: $sidebarVisibility)
                    .padding(.leading, TitleBar.sidebarButtonLeading(isFullScreen: isFullScreen))
            }
        }
    }

    /// The worktree, with the title row above it.
    private var worktreeColumn: some View {
        VStack(spacing: 0) {
            titleRow
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: Bool.self) { PanelArrangement.fitsBeside(width: $0.size.width) } action: { fitsPanelsBeside = $0 }
                .onGeometryChange(for: Bool.self) { PanelArrangement.fitsBeside(width: $0.size.width, review: PanelArrangement.minimumBlameWidth) } action: { fitsBlameBeside = $0 }
        }
        // The title row goes up to the top of the window, where the traffic
        // lights are.
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.surface)
    }

    /// Whether the window shows one repository with no sidebar (decision 169).
    private var isStandalone: Bool { window?.isStandalone == true }

    /// What the menu commands that need the sidebar act on, which a
    /// standalone window doesn't have.
    private var focusedSelection: Binding<WorktreeSelection?>? { isStandalone ? nil : selection }
    private var focusedSidebarVisibility: Binding<SidebarVisibility>? { isStandalone ? nil : $sidebarVisibility }
    private var focusedAsksToClone: Binding<Bool>? { isStandalone ? nil : $asksToClone }

    /// Shows Settings on this window at a page or an agent's page. Storing the
    /// destination first means a sheet that's already showing goes there too.
    private var openSettings: ShowSettingsAction {
        let showsSettings = $showsSettings
        return ShowSettingsAction(window: settingsWindow) { destination in
            destination.store()
            showsSettings.wrappedValue = true
        }
    }

    /// Where the files and the diff go: beside history when the middle of the
    /// window has room. While they're maximized they cover it instead, as they
    /// do in a narrow window. Blame goes under history too, until there's room for its gutter and the
    /// code beside it.
    private func panelArrangement(of model: RepositoryModel) -> PanelArrangement {
        if case .failed = model.phase { return .under }
        let fits = model.showsBlame ? fitsBlameBeside : fitsPanelsBeside
        return fits && lowerPanelSize != .maximized ? .beside : .under
    }

    /// What shows another of a repository's worktrees in the window, by its
    /// folder, because of its row in history, or of a branch that it has
    /// checked out. The branch's commit is selected then, rather than the
    /// worktree's changes.
    private func showWorktree(of selected: WorktreeSelection, session: RepositorySession) -> (String, ObjectID?) -> Void {
        { worktree, commit in
            let shown = WorktreeSelection(repository: selected.repository, worktree: worktree)
            selection.wrappedValue = shown
            if let commit { model(for: shown, session: session).select(commit: commit) }
        }
    }

    private func model(for selected: WorktreeSelection, session: RepositorySession) -> RepositoryModel {
        let isBare = list.repository(at: selected.repository)?.worktrees.first { $0.path == selected.worktree }?.isBare ?? false
        let model = recent.model(for: selected, session: session, isBare: isBare) { [list] count, failure in
            list.setUncommittedFiles(count, failure: failure, in: selected)
        } reportConflicts: { [list] hasConflicts in
            list.setHasConflicts(hasConflicts, in: selected)
        } reportBranchChange: { [list] in
            await list.refresh(repositoryAt: selected.repository)
        }
        model.agentState = { [agentMonitor, list] in agentMonitor.summary(forWorktree: selected.worktree, in: list)?.state }
        return model
    }

    @ViewBuilder private var detail: some View {
        switch gitProvider.state {
        case .locating:
            ProgressView()
                .controlSize(.small)
        case .failed(let error):
            ContentUnavailableView {
                Label("Can't Use Git", icon: .warning)
            } description: {
                Text(error.description)
            } actions: {
                // Where every git Roga found is listed, to choose another.
                Button("Git Settings…") { openSettings(.page(.git)) }
            }
        case .ready:
            if let selected = window?.selection, let repository = list.repository(at: selected.repository) {
                detail(repository, selected)
            } else if let standaloneFailure {
                ContentUnavailableView {
                    Label("Can't Open \(standaloneFailure.folderName)", icon: .warning)
                } description: {
                    Text(standaloneFailure.message)
                } actions: {
                    Button("Close Window", action: closeWindow)
                }
            } else if folderRequest != nil || isStandalone {
                ProgressView()
                    .controlSize(.small)
            } else if list.repositories.isEmpty {
                ContentUnavailableView {
                    Label("No Repository Open", icon: .folder)
                } description: {
                    Text("Open a repository to see its history.")
                } actions: {
                    Button("Open Repository…", action: open)
                    Button("Clone Repository…", action: cloneRepository)
                }
            } else {
                ContentUnavailableView {
                    Label("No Worktree Selected", icon: .panelLeft)
                } description: {
                    Text("Choose a worktree in the sidebar to see its history.")
                }
            }
        }
    }

    @ViewBuilder private func detail(_ repository: ListedRepository, _ selected: WorktreeSelection) -> some View {
        switch repository.state {
        case .opening:
            ProgressView()
                .controlSize(.small)
        case .missing:
            ContentUnavailableView {
                Label("Can't Find \(repository.name)", icon: .folderSearch)
            } description: {
                Text("The repository may have been moved or deleted from \(repository.path).")
            } actions: {
                if isStandalone {
                    Button("Close Window", action: closeWindow)
                } else {
                    Button("Locate…") { locate(repository) }
                    Button("Remove from Sidebar") { list.remove(repository) }
                }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Can't Show \(repository.name)", icon: .warning)
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await list.refresh() } }
            }
        case .cloning(let job):
            ContentUnavailableView {
                Label("Cloning \(repository.name)", icon: .cloudDownload)
            } description: {
                Text(CloneLine(job: job).spoken)
            } actions: {
                Button("Cancel Clone") { list.cancelClone(repository) }
                    .disabled(job.isCancelling)
            }
        case .open(let session):
            if let worktree = repository.worktrees.first(where: { $0.path == selected.worktree }) {
                let model = self.model(for: selected, session: session)
                let showWorktree = self.showWorktree(of: selected, session: session)
                let arrangement = panelArrangement(of: model)
                let actions = worktreeActions(in: repository)
                // A narrow window has the branch in a row above history, which
                // stays while the panels under it are maximized. A wide one has
                // it in the title row, and what happened over the pane.
                VStack(spacing: 0) {
                    if !fitsPanelsBeside {
                        BranchBar(
                            model: model,
                            worktree: worktree,
                            monitor: agentMonitor,
                            list: list,
                            repositoryName: repository.name,
                            folderName: repository.folderName,
                            actions: actions,
                            showWorktree: showWorktree
                        )
                        .id(selected)
                    }
                    RepositoryView(
                        model: model,
                        arrangement: arrangement,
                        isWide: fitsPanelsBeside,
                        showWorktree: showWorktree,
                        lowerPanelSize: fitsPanelsBeside ? $lowerPanelSize.withoutMinimized : $lowerPanelSize
                    ) {
                        PaneStatus(model: model, worktree: worktree, monitor: agentMonitor, list: list, folderName: repository.folderName)
                    }
                }
                .environment(\.worktreeRowMenu, worktreeRowMenu(in: repository))
                .environment(\.canMinimizePanels, !fitsPanelsBeside)
                .focusedSceneValue(\.canMinimizePanels, !fitsPanelsBeside)
                // For who the worktree's commits go out as, in the message box
                // (decision 105).
                .environment(repository)
                // The graph stays as the window goes from one of the
                // repository's worktrees to another, and what belongs to the
                // worktree around it has an identity of its own.
                .id(selected.repository)
            } else {
                // The worktree is gone, and resolving the selection moves the
                // window to the main worktree.
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var shown: (ListedRepository, Worktree?)? {
        guard let selected = window?.selection, let repository = list.repository(at: selected.repository) else { return nil }
        return (repository, repository.worktrees.first { $0.path == selected.worktree })
    }

    private var title: String { shown?.0.name ?? "Roga" }

    /// The model of the worktree the window shows, once its repository is open.
    private var shownModel: RepositoryModel? {
        guard let selected = window?.selection, let (repository, worktree) = shown, worktree != nil,
              case .open(let session) = repository.state else { return nil }
        return model(for: selected, session: session)
    }

    /// The middle's part of the row along the top of the window, which Roga
    /// draws itself (decision 96). It has the shown repository's name, whose
    /// menu lists its worktrees, and how many of its agents are waiting, working
    /// and finished (decision 176). Both keep clear of the traffic lights and
    /// the sidebar's button, which stay in the window's corner, wherever the
    /// row is as the sidebar shows or hides. At the row's end is who the
    /// repository's commits go out as, for every worktree and agent in it
    /// (decision 105), and the button that opens the refs card.
    private var titleRow: some View {
        HStack(spacing: 0) {
            repositoryBar
                .padding(.leading, titleRowLeading + 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .clipped()
            // History's order is at the end of the branch's row, when there is
            // one.
            if let model = shownModel, model.phase.isReady, fitsPanelsBeside {
                HistoryCommands(model: model)
                    .padding(.leading, 8)
            }
            if let repository = shown?.0 {
                IdentityButton(repository: repository, list: list)
                    .padding(.leading, 8)
            }
            if let model = shownModel, let (repository, worktree) = shown, let worktree, let selected = window?.selection, case .open(let session) = repository.state {
                RefsButton(
                    model: model,
                    worktree: worktree,
                    repositoryName: repository.name,
                    folderName: repository.folderName,
                    actions: worktreeActions(in: repository),
                    showWorktree: showWorktree(of: selected, session: session)
                )
                .id(selected)
                .padding(.leading, 8)
            }
        }
        .padding(.trailing, TitleBar.trailingInset)
        .frame(height: TitleBar.height)
        .animation(.easeOut(duration: 0.2), value: shown?.0.identity == nil)
        .background {
            TitleRowDragArea()
        }
        // Behind the drag area, which has to be on top to take presses.
        .background(Palette.titleRow)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { titleRowMinX = $0 }
    }

    /// How much of the middle's row, from its leading end, the traffic lights
    /// and the sidebar's button cover. While the sidebar is hidden, the row
    /// starts at the window's edge, under both. While it shows, they're over
    /// the sidebar, once the row has moved out from under them, which the
    /// row's position says only after the frame where the sidebar shows.
    private var titleRowLeading: CGFloat {
        if isStandalone { return TitleBar.standaloneCornerWidth(isFullScreen: isFullScreen) }
        let corner = TitleBar.cornerWidth(isFullScreen: isFullScreen)
        if !sidebarVisibility.isShown { return corner }
        return max(0, corner - titleRowMinX)
    }

    @ViewBuilder private var repositoryBar: some View {
        if let selected = window?.selection, let repository = shown?.0, !repository.worktrees.isEmpty {
            RepositoryBar(
                repository: repository,
                shown: selected.worktree,
                model: shownModel,
                monitor: agentMonitor,
                list: list,
                actions: worktreeActions(in: repository),
                newWorktree: $newWorktree,
                create: createWorktree,
                branch: titleRowBranch
            )
        } else {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .help(title)
                // In line with the icon of a repository's name.
                .padding(.leading, 9)
        }
    }

    /// The branch after the repository's name, in a window wide enough to have
    /// no row for it (decision 189).
    private var titleRowBranch: TitleRowBranch? {
        guard fitsPanelsBeside, let model = shownModel, let selected = window?.selection, let (repository, worktree) = shown, let worktree,
              case .open(let session) = repository.state else { return nil }
        return TitleRowBranch(
            model: model,
            worktree: worktree,
            repositoryName: repository.name,
            folderName: repository.folderName,
            actions: worktreeActions(in: repository),
            showWorktree: showWorktree(of: selected, session: session)
        )
    }

    /// What the rows of a repository's worktrees do, which is what the rows of
    /// the sidebar do for them.
    private func worktreeActions(in repository: ListedRepository) -> WorktreeActions {
        func selected(_ folder: String) -> WorktreeSelection {
            WorktreeSelection(repository: repository.path, worktree: folder)
        }
        return WorktreeActions(
            repository: repository,
            show: { folder in
                selection.wrappedValue = selected(folder)
            },
            // A standalone window's worktrees open in standalone windows.
            openInNewWindow: { folder in
                openWindow(value: WorkspaceWindow(selection: selected(folder), isStandalone: isStandalone))
            },
            newWorktree: { folder, place in
                newWorktree = NewWorktreeRequest(start: selected(folder), place: place)
            },
            locate: { worktree in
                repairs.locate(worktree, in: repository, list: list) { selection.wrappedValue = $0 }
            },
            delete: { worktree in
                deletions.askToDelete(worktree, in: repository, list: list)
            },
            unlock: { worktree in
                repairs.unlock(worktree, in: repository, list: list)
            },
            removeRepository: isStandalone ? nil : { list.remove(repository) }
        )
    }

    /// What right-clicking a worktree's row in history offers, by its folder.
    private func worktreeRowMenu(in repository: ListedRepository) -> (String) -> [RefMenu.Entry] {
        let actions = worktreeActions(in: repository)
        let terminal = terminal
        return { folder in
            guard let worktree = repository.worktrees.first(where: { $0.path == folder }) else { return [] }
            return actions.menu(forWorktree: worktree, terminal: terminal.installedOrTerminal)
        }
    }

    /// Deletes the worktree on screen, for the menu bar's Delete Worktree… in a
    /// standalone window, where there's no sidebar to select it in.
    private var deleteShownWorktree: (() -> Void)? {
        guard isStandalone, let (repository, worktree) = shown, let worktree, !worktree.isMain,
              !repository.deletingWorktrees.contains(worktree.path) else { return nil }
        return { deletions.askToDelete(worktree, in: repository, list: list) }
    }

    /// What the menu bar's worktree commands do for the worktree on screen.
    private func worktreeMenuActions(shown worktree: Worktree, selected: WorktreeSelection, model: RepositoryModel?) -> WorktreeMenu.Actions {
        WorktreeMenu.Actions(
            show: { folder in
                selection.wrappedValue = WorktreeSelection(repository: selected.repository, worktree: folder)
            },
            newWorktree: model.flatMap { model in
                model.branch.isBusy || worktree.isBare ? nil : { startNewWorktree(from: selected) }
            },
            reveal: reveal,
            openInTerminal: openInTerminal
        )
    }

    /// What the menu bar does with the worktree on screen, and the other
    /// worktrees of its repository, in the order git lists them.
    private var worktreeCommands: WorktreeCommands? {
        guard let selected = window?.selection, let (repository, worktree) = shown, let worktree else { return nil }
        return WorktreeMenu.commands(of: repository, shown: worktree, actions: worktreeMenuActions(shown: worktree, selected: selected, model: shownModel))
    }

    private func open() {
        openRepository(list: list) { selection.wrappedValue = $0 }
    }

    /// Opens Add Repositories on its clone form. The sidebar shows it, since
    /// the popover hangs from its row.
    private func cloneRepository() {
        asksToClone = true
    }

    private func locate(_ repository: ListedRepository) {
        locateRepository(repository, list: list) { selection.wrappedValue = $0 }
    }

    /// What the menu bar's New Worktree… does for the worktree on screen: it opens
    /// the card under the repository's name (decision 176), which shows whether
    /// or not the sidebar does, so there's always somewhere to hang it from.
    private func startNewWorktree(from selected: WorktreeSelection) {
        newWorktree = NewWorktreeRequest(start: selected)
    }

    /// Makes a new branch in a new worktree, from the worktree of the row whose
    /// popover asked, and shows it. The window needn't show that worktree
    /// first, so the command runs here rather than through its model, which may
    /// not exist (decision 82).
    ///
    /// In a repository jj shares, it makes a jj workspace named `name`
    /// instead (decision 146), which from a git worktree starts on that
    /// worktree's branch (decision 147).
    ///
    /// - Returns: What git or jj said if it refused, which the popover shows.
    private func createWorktree(from row: WorktreeSelection, named name: String) async -> String? {
        guard let repository = list.repository(at: row.repository), case .open(let session) = repository.state else { return nil }
        // Nothing runs in a worktree while git does something else there, as in
        // the title row.
        let model = recent.existingModel(for: row)
        if model?.branch.isBusy == true {
            return "Wait for the current Git operation to finish, then try again."
        }
        let isCreated: (Worktree) -> Bool
        do {
            if session.location.isJJ {
                let revision = repository.worktrees.first { $0.path == row.worktree }?.newWorkspaceStart?.revision
                let folder = Self.resolved(try await session.create(NewWorkspace(name: name, revision: revision), from: row.worktree))
                isCreated = { Self.resolved($0.path) == folder }
            } else {
                try await session.create(NewBranch(name: name, inNewWorktree: true), in: row.worktree)
                isCreated = { $0.branch == Ref.branchPrefix + name }
            }
        } catch {
            return error.dialogMessage
        }
        if newWorktreeRow == row { newWorktreeRow = nil }
        if newWorktree?.start == row { newWorktree = nil }
        // The window can only show a worktree the sidebar knows about.
        await list.refresh(repositoryAt: row.repository)
        model?.refsChanged()
        if let created = try? await session.worktrees().first(where: isCreated) {
            showWorktree(of: row, session: session)(created.path, created.head)
        }
        return nil
    }

    /// A folder's path with its links followed, as git lists a worktree's.
    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}

/// The models of the worktrees a window showed last, so that going back to
/// one shows its history at once rather than loading it again.
final class RecentWorktrees {
    /// How many worktrees to keep. History for Linux takes about 30 MB.
    static let limit = 8

    private var models: [WorktreeSelection: RepositoryModel] = [:]
    /// The selections, from the one shown longest ago to the latest.
    private var order: [WorktreeSelection] = []

    /// - Parameters:
    ///   - isBare: Whether the worktree is a bare repository's entry, which
    ///     has no files to list.
    ///   - reportUncommittedFiles: What a new model calls with how many
    ///     uncommitted files it finds, or what git said when it couldn't list
    ///     them.
    ///   - reportConflicts: What a new model calls with whether it finds conflicts.
    ///   - reportBranchChange: What a new model calls when it has put the
    ///     worktree on another branch or made a new worktree, which returns once
    ///     the sidebar knows.
    func model(
        for selection: WorktreeSelection,
        session: RepositorySession,
        isBare: Bool = false,
        reportUncommittedFiles: @escaping (_ count: Int, _ failure: String?) -> Void = { _, _ in },
        reportConflicts: @escaping (Bool) -> Void = { _ in },
        reportBranchChange: @escaping () async -> Void = {}
    ) -> RepositoryModel {
        order.removeAll { $0 == selection }
        order.append(selection)
        // A repository that was removed and added again has a new session.
        if let model = models[selection], model.session === session { return model }
        let model = RepositoryModel(
            session: session,
            worktree: selection.worktree,
            isBare: isBare,
            reportUncommittedFiles: reportUncommittedFiles,
            reportConflicts: reportConflicts,
            reportBranchChange: reportBranchChange
        )
        models[selection] = model
        while order.count > Self.limit {
            models[order.removeFirst()] = nil
        }
        return model
    }

    /// The model of a worktree the window showed lately, without making one or
    /// counting it as shown.
    func existingModel(for selection: WorktreeSelection) -> RepositoryModel? {
        models[selection]
    }
}

/// The NSWindow a view is in, kept weakly, so that holding it in a view's
/// state doesn't keep a closed window alive.
@MainActor private final class HostWindow {
    weak var window: NSWindow?
}
