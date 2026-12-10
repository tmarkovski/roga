import AppKit
import SwiftUI
import RogaUI

@main
struct RogaApplication: App {
    /// Takes the folders Roga is asked to open from outside (decision 169).
    @NSApplicationDelegateAdaptor(RogaAppDelegate.self) private var appDelegate
    /// Sparkle, which finds new versions of Roga and installs them.
    private let sparkle: SparkleUpdates
    /// What every window and Settings show of Sparkle: a new version waiting,
    /// and whether it checks and downloads by itself.
    @State private var updates: Updates

    /// The git every window uses, which Roga finds once at launch.
    @State private var gitProvider = GitProvider()
    /// The repositories in the sidebar, which every window lists.
    @State private var repositories: RepositoryList
    /// Setup, which every window shows the first time Roga runs, in place
    /// of the sidebar and a worktree.
    @State private var setup: SetupModel
    /// Settings asked for with no window open, which the next window shows.
    @State private var settingsRequest = SettingsRequest()
    /// Report an Issue… chosen with no window open, which the next window
    /// shows.
    @State private var issueReportRequest = IssueReportRequest()
    /// The agents' command-line tools, which every window uses, and which
    /// start once git is ready (decision 41).
    @State private var agents = AgentProvider(supportFolder: AgentProvider.standardSupportFolder, helperPath: AgentProvider.bundledHelperPath)
    /// What the agents' hooks say they're doing, for the sidebar's marks.
    @State private var agentMonitor = AgentMonitor(supportFolder: AgentProvider.standardSupportFolder)

    init() {
        // Before a repository opens, because each one in the sidebar keeps
        // about a dozen files open, and macOS starts an app with room for 256.
        OpenFileLimit.raise()
        // Repositories are switched in the sidebar (decision 13).
        NSWindow.allowsAutomaticWindowTabbing = false
        let updates = Updates()
        _updates = State(initialValue: updates)
        sparkle = SparkleUpdates(updates: updates)
        let repositories = RepositoryList()
        _repositories = State(initialValue: repositories)
        // Anyone with repositories in the sidebar was using Roga before
        // setup existed, and doesn't see it.
        _setup = State(initialValue: SetupModel(hasRepositories: !repositories.repositories.isEmpty))
        // Before any window shows, so that a dark theme never starts light.
        AppTheme.applyStored()
    }

    var body: some Scene {
        // SwiftUI saves the worktree each window shows, and restores it with
        // the window when macOS restores windows.
        WindowGroup(id: "workspace", for: WorkspaceWindow.self) { $window in
            WorkspaceView(window: $window)
                .environment(gitProvider)
                .environment(repositories)
                .environment(settingsRequest)
                .environment(issueReportRequest)
                .environment(agents)
                .environment(agentMonitor)
                .environment(updates)
                .environment(setup)
                .environment(FolderRequests.shared)
        }
        // Wide enough for the sidebar, the refs panel and the panels between
        // them. On a smaller screen, `WindowFitsScreen` trims it to fit.
        .defaultSize(WindowSize.preferred)
        // Roga draws the row along the top itself (decision 96).
        .windowStyle(.hiddenTitleBar)
        .commands {
            AboutCommands()
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: sparkle.updater)
            }
            RepositoryCommands(list: repositories, agents: agents)
            SettingsCommands(request: settingsRequest)
            HelpCommands(request: issueReportRequest)
            FolderRequestCommands(requests: .shared)
        }
        // Roga's own About window, in place of the standard panel (decision
        // 130). It opens from the app menu only, so it isn't listed in the
        // Window menu.
        Window("About Roga", id: AboutView.windowID) {
            AboutView()
                .environment(gitProvider)
                .environment(updates)
                .windowMinimizeBehavior(.disabled)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultPosition(.center)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
        #if DEBUG
        // For looking at the house's animations up close. It's listed in the
        // Window menu, in debug builds only.
        Window("House Animations", id: "house-animations") {
            HouseAnimationDemo()
        }
        .defaultSize(width: 1000, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        #endif
    }
}
