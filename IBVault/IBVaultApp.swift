import SwiftUI
import SwiftData
import UserNotifications

@main
struct IBVaultApp: App {
    @AppStorage("appAppearance") private var appAppearanceRaw = IBAppearance.dark.rawValue
    private var appAppearance: IBAppearance { IBAppearance(rawValue: appAppearanceRaw) ?? .dark }

    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(appAppearance.colorScheme)
                .tint(IBColors.accent)
        }
        .modelContainer(Self.makeModelContainer())
        #if os(macOS)
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.automatic)
        .windowToolbarStyle(.unified)
        .commands {
            IBVaultCommands()
        }
        #endif
    }

    private static let schema = Schema([
            Subject.self,
            StudyCard.self,
            ReviewSession.self,
            Grade.self,
            UserProfile.self,
            Achievement.self,
            ARIAMemory.self,
            ARIAChatSession.self,
            ChatMessage.self,
            StudyActivity.self,
            StudySession.self,
            StudyPlan.self,
            SubjectTrack.self,
            UnitState.self,
            CurriculumNode.self,
            WeeklyChallenge.self,
            AcademicImport.self,
            AcademicAssessment.self,
            AcademicAssessmentMapping.self,
            AcademicReportSnapshot.self,
            ExternalActivity.self
    ])

    private static func makeModelContainer() -> ModelContainer {
        // A test host must never seed, migrate or quarantine the learner's store.
        if AppEnvironment.isRunningTests {
            do {
                return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            } catch {
                fatalError("Could not create the isolated test store: \(error)")
            }
        }
        let fileManager = FileManager.default
        let legacyURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("default.store")
        let containerURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.nootstudy.ibvault.app/Data/Library/Application Support/default.store")

        // Older local builds opened the uncontainerized store. Prefer the
        // existing app-container store when it is present so upgrades retain
        // the user's cards and study history.
        let url: URL
        if fileManager.fileExists(atPath: containerURL.path) {
            url = containerURL
        } else {
            url = legacyURL
        }

        let configuration = ModelConfiguration(
            schema: schema,
            url: url,
            cloudKitDatabase: .none
        )
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // A corrupt/unreadable store used to crash the app on launch.
            // Preserve it (and its sidecars, together) in a quarantine folder,
            // then start with a fresh store so the app still opens. The original
            // files are never deleted and can be recovered manually.
            guard let quarantined = quarantineStore(at: url) else {
                fatalError("Could not open Noot Study data store: \(error)")
            }
            do {
                let container = try ModelContainer(for: schema, configurations: [configuration])
                storeRecoveryNotice = "Noot Study could not open its saved data, so it started with a fresh store. Your previous data was preserved in \(quarantined.lastPathComponent)."
                return container
            } catch {
                fatalError("Could not open a fresh Noot Study data store: \(error)")
            }
        }
    }

    /// Set when a corrupt store is quarantined at launch; read once by RootView.
    private(set) static var storeRecoveryNotice: String?

    static func consumeStoreRecoveryNotice() -> String? {
        defer { storeRecoveryNotice = nil }
        return storeRecoveryNotice
    }

    /// Moves the store and its `-wal`/`-shm` sidecars together into a
    /// timestamped folder next to the original.
    private static func quarantineStore(at url: URL) -> URL? {
        let fileManager = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let folder = url.deletingLastPathComponent()
            .appendingPathComponent("NootStudy Store Recovery \(stamp)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let source = URL(fileURLWithPath: url.path + suffix)
                guard fileManager.fileExists(atPath: source.path) else { continue }
                try fileManager.moveItem(
                    at: source,
                    to: folder.appendingPathComponent(source.lastPathComponent)
                )
            }
            return folder
        } catch {
            return nil
        }
    }
}

#if os(macOS)
enum IBVaultAppCommand: String, CaseIterable, Sendable {
    case showDashboard
    case showSubjects
    case showStudySessions
    case showReview
    case showARIA
    case showAnalytics
    case showRecommendations
    case showPredictions
    case showProfile
    case showSettings
    case refreshReviewQueue

    var targetTab: NavigationTab? {
        switch self {
        case .showDashboard: return .dashboard
        case .showSubjects: return .subjects
        case .showStudySessions: return .studySessions
        case .showReview: return .review
        case .showARIA: return .aria
        case .showAnalytics: return .analytics
        case .showRecommendations: return .recommendations
        case .showPredictions: return .predictions
        case .showProfile: return .profile
        case .showSettings: return .settings
        case .refreshReviewQueue: return nil
        }
    }

    var notificationPayload: String { rawValue }

    static func fromNotificationPayload(_ payload: Any?) -> IBVaultAppCommand? {
        guard let rawValue = payload as? String else { return nil }
        return IBVaultAppCommand(rawValue: rawValue)
    }
}

extension Notification.Name {
    static let ibVaultAppCommand = Notification.Name("IBVaultAppCommand")
}

struct IBVaultCommands: Commands {
    var body: some Commands {
        CommandMenu("Study") {
            Button("Dashboard") { post(.showDashboard) }
                .keyboardShortcut("1", modifiers: [.command])
            Button("Subjects") { post(.showSubjects) }
                .keyboardShortcut("2", modifiers: [.command])
            Button("Study Sessions") { post(.showStudySessions) }
                .keyboardShortcut("3", modifiers: [.command])
            Button("Review Queue") { post(.showReview) }
                .keyboardShortcut("4", modifiers: [.command])

            Divider()

            Button("Refresh Review Queue") { post(.refreshReviewQueue) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        CommandMenu("Assistant") {
            Button("Study Coach") { post(.showARIA) }
                .keyboardShortcut("5", modifiers: [.command])
        }

        CommandMenu("Insights") {
            Button("Analytics") { post(.showAnalytics) }
                .keyboardShortcut("6", modifiers: [.command])
            Button("Recommendations") { post(.showRecommendations) }
                .keyboardShortcut("7", modifiers: [.command])
            Button("Predictions") { post(.showPredictions) }
                .keyboardShortcut("8", modifiers: [.command])
        }

        CommandMenu("Account") {
            Button("Profile") { post(.showProfile) }
                .keyboardShortcut("9", modifiers: [.command])
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings...") { post(.showSettings) }
                .keyboardShortcut(",", modifiers: [.command])
        }
    }

    private func post(_ command: IBVaultAppCommand) {
        NotificationCenter.default.post(
            name: .ibVaultAppCommand,
            object: command.notificationPayload
        )
    }
}
#endif


struct RootView: View {
    @Environment(\.modelContext) private var context
    // Only profiles drive the root's routing, so this is the sole live query.
    // Cards, reviews, and sessions are fetched on demand by the one-time launch
    // migrations below; observing them here re-rendered the whole app on every
    // card rating while holding entire tables in memory.
    @Query private var profiles: [UserProfile]
    @State private var hasAttemptedAutomaticBackup = false
    @State private var hasReconciledAchievements = false
    @State private var hasRecomputedProgression = false
    @State private var hasSynchronizedCurriculum = false
    @State private var hasMigratedFSRS = false
    @State private var hasNormalizedLegacySessions = false
    @State private var hasMergedHistoricalEvidence = false
    @State private var hasStartedBridge = false
    @State private var bridgeController: IntegrationBridgeController?
    @State private var launchError: String?

    private var orderedProfiles: [UserProfile] {
        profiles.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private var primaryProfile: UserProfile? {
        orderedProfiles.first(where: { $0.onboardingCompleted }) ?? orderedProfiles.first
    }

    var body: some View {
        Group {
            if let profile = primaryProfile {
                if profile.onboardingCompleted {
                    ContentView()
                        .environment(bridgeController)
                } else {
                    OnboardingView()
                        .environment(bridgeController)
                }
            } else {
                OnboardingView()
                    .environment(bridgeController)
                    .onAppear {
                        let profile = UserProfile()
                        context.insert(profile)
                    }
            }
        }
        // Deliberately outside the branches above: an upgrading user already
        // has a profile, so anything hung off the "no profile yet" path never
        // runs for them.
        .task {
            if let notice = IBVaultApp.consumeStoreRecoveryNotice() {
                launchError = notice
            }
            // Let the window draw its first frame before touching the store.
            await Task.yield()
            preparePersistentStateIfNeeded()
            startBridgeIfNeeded()
        }
        .onDisappear {
            bridgeController?.stop()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            CalendarSyncCoordinator()
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { launchError != nil },
                set: { if !$0 { launchError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { launchError = nil }
        } message: {
            Text(launchError ?? "")
        }
    }

    private func migrateFSRSIfNeeded() {
        guard !hasMigratedFSRS else { return }
        hasMigratedFSRS = true
        let cards = (try? context.fetch(FetchDescriptor<StudyCard>())) ?? []
        let reviewSessions = (try? context.fetch(FetchDescriptor<ReviewSession>())) ?? []
        FSRSScheduler.migrate(cards: cards, reviewSessions: reviewSessions)
        do {
            try context.save()
        } catch {
            launchError = "Could not update review scheduling: \(error.localizedDescription)"
        }
    }

    private func normalizeLegacySessionsIfNeeded() {
        guard !hasNormalizedLegacySessions else { return }
        hasNormalizedLegacySessions = true
        var changed = false
        // Fetch fresh here rather than holding live queries: the FSRS migration
        // above may already have saved, and this is a one-shot launch pass.
        let studySessions = (try? context.fetch(FetchDescriptor<StudySession>())) ?? []
        let reviewSessions = (try? context.fetch(FetchDescriptor<ReviewSession>())) ?? []

        for session in studySessions where session.evidenceVersion == nil {
            let matchingReviews = reviewSessions.filter { review in
                review.subjectName.caseInsensitiveCompare(session.subjectName) == .orderedSame &&
                    review.timestamp >= session.startDate.addingTimeInterval(-60) &&
                    review.timestamp <= session.endDate.addingTimeInterval(300)
            }
            if session.cardsReviewed > matchingReviews.count {
                session.cardsReviewed = matchingReviews.count
                session.correctCount = matchingReviews.filter(\.wasCorrect).count
                session.reviewedCardIDs = matchingReviews.map(\.cardID)
                changed = true
            }
            for review in matchingReviews where review.studySessionID == nil {
                review.studySessionID = session.id
                changed = true
            }
            session.evidenceVersion = 0
            changed = true
        }

        if changed {
            do {
                try context.save()
            } catch {
                launchError = "Could not update legacy study history: \(error.localizedDescription)"
            }
        }
    }

    private func synchronizeCurriculumIfNeeded() {
        guard !hasSynchronizedCurriculum else { return }
        hasSynchronizedCurriculum = true
        if !SyllabusSeeder.seedIfNeeded(context: context) {
            launchError = "The curriculum update could not be saved. Your previous data remains available."
        }
    }

    /// Runs once, after the launch backup. Later builds pay XP as each card is
    /// rated, so anything still unlogged after this was already paid.
    private func creditUnpaidReviewsIfNeeded() {
        let key = "IBVaultUnpaidReviewsCredited.v1"
        guard !AppEnvironment.isRunningTests, !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try UnpaidReviewRepair.run(context: context)
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            context.rollback()
        }
    }

    private func reconcileAchievementsIfNeeded() {
        guard !hasReconciledAchievements else { return }
        hasReconciledAchievements = true
        Achievement.reconcile(context: context)
    }

    /// Progression otherwise only recomputes when a session completes, so an
    /// existing user would open the app at Electron III with their whole review
    /// history ignored until they happened to finish another session. Events are
    /// discarded here deliberately: launch is not a moment to fire a rank-up
    /// celebration for work done days ago.
    private func recomputeProgressionIfNeeded() {
        guard !hasRecomputedProgression else { return }
        hasRecomputedProgression = true
        ProgressionService.recompute(context: context)
    }

    private func preparePersistentStateIfNeeded() {
        guard triggerAutomaticBackupIfNeeded() else { return }
        mergeHistoricalEvidenceIfNeeded()
        synchronizeCurriculumIfNeeded()
        migrateFSRSIfNeeded()
        normalizeLegacySessionsIfNeeded()
        creditUnpaidReviewsIfNeeded()
        reconcileAchievementsIfNeeded()
        recomputeProgressionIfNeeded()
        // Replaces the old repeating request and re-arms it past a skipped day.
        if let primaryProfile { NotificationService.refreshStreakWarning(for: primaryProfile) }
    }

    private func mergeHistoricalEvidenceIfNeeded() {
        guard !AppEnvironment.isRunningTests, !hasMergedHistoricalEvidence else { return }
        hasMergedHistoricalEvidence = true
        let backupRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IBVault Backups", isDirectory: true)
        let directory = ((try? FileManager.default.contentsOfDirectory(
            at: backupRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        )) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("backup_") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .first
        guard let directory,
              FileManager.default.fileExists(atPath: directory.appendingPathComponent("backup_meta.json").path),
              !UserDefaults.standard.bool(forKey: "IBVaultHistoricalEvidenceMerged.v1") else { return }
        do {
            try BackupService.mergeHistoricalEvidence(from: directory, context: context)
            UserDefaults.standard.set(true, forKey: "IBVaultHistoricalEvidenceMerged.v1")
        } catch {
            launchError = "Could not recover historical study evidence: \(error.localizedDescription)"
        }
    }

    @discardableResult
    private func triggerAutomaticBackupIfNeeded() -> Bool {
        guard !hasAttemptedAutomaticBackup else { return launchError == nil }
        hasAttemptedAutomaticBackup = true
        // The test host's in-memory store must not land among the learner's backups.
        guard !AppEnvironment.isRunningTests else { return true }

        do {
            try BackupService.autoBackupIfNeeded(context: context)
            return true
        } catch {
            launchError = "Automatic backup failed: \(error.localizedDescription)"
            return false
        }
    }

    private func startBridgeIfNeeded() {
        guard !hasStartedBridge else { return }
        hasStartedBridge = true
        let controller = IntegrationBridgeController(container: context.container)
        bridgeController = controller
        controller.start()
    }

}

#if os(macOS)
class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        // Bridge stops on quit; the listener is tied to the process lifecycle.
        // Persisted port remains for next launch.
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Appearance is driven by SwiftUI preferredColorScheme (AppStorage).
        // Do not force NSApp.appearance; the AppStorage default is Dark.

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        // A restored window frame can land off-screen or be taller than the
        // visible display, which makes the top (title bar, menus) unreachable.
        // Fit and center the window once the app is up.
        DispatchQueue.main.async {
            for window in NSApp.windows where window.canBecomeMain || window.isVisible {
                self.fitWindowToScreen(window)
            }
        }
    }

    private func fitWindowToScreen(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = window.frame

        // Never let a restored frame collapse the window into an unusable strip.
        let minWidth: CGFloat = 820
        let minHeight: CGFloat = 560
        if frame.width < minWidth { frame.size.width = minWidth }
        if frame.height < minHeight { frame.size.height = minHeight }

        if frame.height > visible.height - 20 {
            frame.size.height = visible.height - 20
        }
        if frame.width > visible.width {
            frame.size.width = visible.width
        }
        // If the top is off-screen (restored above the display) or the window
        // does not meaningfully intersect the visible area, center it.
        let intersects = frame.intersects(visible)
        let topOffScreen = frame.maxY > visible.maxY + 2
        if !intersects || topOffScreen {
            frame.origin.x = visible.midX - frame.width / 2
            frame.origin.y = visible.minY + max((visible.height - frame.height) / 2, 0)
            window.setFrame(frame, display: true)
        }
    }
    
    // Allow notifications to show even when the app is focused
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .badge, .sound])
    }
}
#endif
