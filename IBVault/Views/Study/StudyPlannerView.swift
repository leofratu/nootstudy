import SwiftUI
import SwiftData

struct StudyPlannerView: View {
    enum PresentedSheet: Identifiable {
        case newSession(Date?)
        case plan(StudyPlan)
        case history(StudySession)
        case completed(StudyPlan)
        case review(StudySession)

        static func destination(for plan: StudyPlan, sessions: [StudySession]) -> Self {
            guard plan.isCompleted else { return .plan(plan) }
            if let session = sessions.first(where: { $0.sourcePlanID == plan.id }) {
                return .history(session)
            }
            return .completed(plan)
        }

        var id: String {
            switch self {
            case .newSession: return "new-session"
            case .plan(let plan): return "plan-\(plan.id.uuidString)"
            case .history(let session): return "history-\(session.id)"
            case .completed(let plan): return "completed-\(plan.id)"
            case .review(let session): return "review-\(session.id.uuidString)"
            }
        }
    }
    @Environment(\.modelContext) private var context
    @Query(sort: \StudyPlan.scheduledDate, order: .forward) private var allPlans: [StudyPlan]
    @Query(sort: \StudySession.startDate, order: .reverse) private var recentSessions: [StudySession]
    @Query private var subjects: [Subject]
    @State private var now = IBLocalClock.now
    @State private var presentedSheet: PresentedSheet?
    @State private var planPendingDeletion: StudyPlan?

    private var upcomingPlans: [StudyPlan] {
        // Today's plans are shown in their own section; excluding them here
        // prevents a same-day plan appearing in both "Today" and "Upcoming".
        allPlans.filter {
            !$0.isFollowUpReview && ($0.isUpcoming || $0.isActive) &&
                !IBLocalClock.calendar.isDate($0.scheduledDate, inSameDayAs: now)
        }
    }

    private var todayPlans: [StudyPlan] {
        let today = IBLocalClock.calendar.startOfDay(for: now)
        let tomorrow = IBLocalClock.calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return allPlans.filter {
            !$0.isFollowUpReview && $0.scheduledDate >= today && $0.scheduledDate < tomorrow && !$0.isCompleted
        }
    }

    private var weekSessionsCount: Int {
        let week = StudyCalendarView.week(containing: now)
        return recentSessions.filter { $0.startDate >= week.start && $0.startDate <= now }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    StudioPageHeader(
                        eyebrow: "Study cadence",
                        title: "Study sessions",
                        subtitle: now.formatted(.dateTime.weekday(.wide).month(.wide).day()),
                        symbol: "calendar.badge.clock",
                        tint: IBColors.accent
                    ) {
                        Button {
                            presentedSheet = .newSession(nil)
                            IBHaptics.medium()
                        } label: {
                            Label("New session", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(IBColors.accent)
                        .keyboardShortcut("n", modifiers: .command)
                    }

                    HStack(spacing: 12) {
                        StudioMetricTile(value: "\(todayPlans.count)", label: "Left today", symbol: "calendar", tint: IBColors.inkTertiary, detail: "Scheduled sessions")
                        StudioMetricTile(value: "\(upcomingPlans.count)", label: "Upcoming", symbol: "clock.arrow.circlepath", tint: IBColors.accent, detail: "Future sessions")
                        StudioMetricTile(value: "\(weekSessionsCount)", label: "This week", symbol: "checkmark.seal.fill", tint: IBColors.inkTertiary, detail: "Logged sessions")
                    }

                    // Today's Sessions
                    if !todayPlans.isEmpty {
                        todaySection
                    }

                    // Calendar
                    StudyCalendarView(now: now, plans: allPlans.filter { !$0.isFollowUpReview }) { plan in
                        openPlan(plan)
                    } onDeletePlan: { plan in
                        planPendingDeletion = plan
                    } onSchedule: { date in
                        presentedSheet = .newSession(date)
                    }

                    // Upcoming
                    if !upcomingPlans.isEmpty {
                        upcomingSection
                    }

                    // Recent Sessions
                    if !recentSessions.isEmpty {
                        recentSessionsSection
                    }

                    // Empty state
                    if allPlans.isEmpty && recentSessions.isEmpty {
                        emptyState
                    }
                }
                .frame(maxWidth: 1240, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(IBColors.canvas)
            .navigationTitle("Study Planner")
            .task {
                while !Task.isCancelled {
                    now = IBLocalClock.now
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .newSession(let date):
                    NewStudySessionView(initialScheduledDate: date)
                case .plan(let plan):
                    if plan.isFollowUpReview {
                        ReviewSessionView(filterSubject: subject(for: plan), filterPlan: plan)
                    } else {
                        ActiveStudySessionView(plan: plan)
                    }
                case .history(let session):
                    historySheet(subject: session.subjectName, date: session.startDate, duration: session.durationFormatted,
                                 scope: session.scopeSummary, notes: session.notes, xp: session.xpEarned)
                case .completed(let plan):
                    historySheet(subject: plan.subjectName, date: plan.scheduledDate, duration: "\(plan.durationMinutes) min planned",
                                 scope: plan.selectionSummary, notes: plan.notes, xp: nil)
                case .review(let session):
                    ReviewSessionView(filterSubject: subject(named: session.subjectName), reviewScopeSession: session)
                }
            }
            .confirmationDialog(
                "Delete this study block?",
                isPresented: Binding(
                    get: { planPendingDeletion != nil },
                    set: { if !$0 { planPendingDeletion = nil } }
                ),
                presenting: planPendingDeletion
            ) { plan in
                Button("Delete block", role: .destructive) {
                    deletePlan(plan)
                    planPendingDeletion = nil
                }
                Button("Cancel", role: .cancel) {
                    planPendingDeletion = nil
                }
            } message: { plan in
                Text("\(plan.subjectName) · \(plan.scheduleLabel). Saved flashcards and completed study history will remain.")
            }
        }
    }

    // MARK: - Today
    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Today")
                    .font(IBTypography.sectionTitle)
                    .foregroundStyle(IBColors.ink)
            }

            ForEach(todayPlans, id: \.id) { plan in
                planRow(plan)
            }
        }
    }

    // MARK: - Upcoming
    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Upcoming")
                    .font(IBTypography.sectionTitle)
                    .foregroundStyle(IBColors.ink)
                Spacer()
                Text("\(upcomingPlans.count)")
                    .font(IBTypography.caption.monospacedDigit())
                    .foregroundStyle(IBColors.inkTertiary)
            }

            ForEach(upcomingPlans, id: \.id) { plan in
                planRow(plan)
            }
        }
    }

    // MARK: - Plan Row
    private func planRow(_ plan: StudyPlan) -> some View {
        Button {
            openPlan(plan)
        } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(IBColors.subjectColor(for: plan.subjectName))
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 3) {
                    Text(plan.subjectName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .help(plan.subjectName)
                    HStack(spacing: 6) {
                        Text(plan.selectionSummary.isEmpty ? plan.scheduleLabel : plan.selectionSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .help(plan.selectionSummary.isEmpty ? plan.scheduleLabel : plan.selectionSummary)
                        if plan.isFollowUpReview {
                            Text("Review")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(IBColors.accent.opacity(0.1)))
                                .foregroundStyle(IBColors.accent)
                        }
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    Text(plan.scheduledTimeFormatted)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("\(plan.durationMinutes)m")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                if plan.isActive {
                    Text("Now")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(IBColors.success.opacity(0.12)))
                        .foregroundStyle(IBColors.success)
                } else {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.quaternary)
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .padding(12)
            .glassCard(cornerRadius: IBRadius.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Recent Sessions
    private var recentSessionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Recent")
                    .font(IBTypography.sectionTitle)
                    .foregroundStyle(IBColors.ink)
            }

            ForEach(recentSessions.prefix(5), id: \.id) { session in
                HStack(spacing: 14) {
                    Button {
                        presentedSheet = .history(session)
                    } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(IBColors.subjectColor(for: session.subjectName))
                                .frame(width: 4, height: 42)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(session.subjectName).font(.headline)
                                if !session.scopeSummary.isEmpty {
                                    Text(session.scopeSummary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                }
                                HStack(spacing: 12) {
                                    Text(session.startDate, format: .dateTime.day().month().hour().minute())
                                    Label(session.durationFormatted, systemImage: "clock")
                                    if session.xpEarned > 0 { Text("+\(session.xpEarned) XP") }
                                    if session.cardsReviewed > 0 {
                                        Label("\(session.cardsReviewed)", systemImage: "square.stack")
                                    }
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if session.cardsReviewed > 0 { retentionBadge(session.retentionPercent) }
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("View session details")
                    Button("Revise") {
                        presentedSheet = .review(session)
                        IBHaptics.light()
                    }
                    .buttonStyle(.bordered)
                }
                .padding(14)
                .glassCard(cornerRadius: IBRadius.md)
            }
        }
    }

    private func historySheet(subject: String, date: Date, duration: String, scope: String, notes: String?, xp: Int?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(subject).font(.title2.bold())
                Spacer()
                Button("Done") { presentedSheet = nil }
                    .keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 16) {
                Text(date, format: .dateTime.day().month().year().hour().minute())
                Label(duration, systemImage: "clock")
                if let xp, xp > 0 { Text("+\(xp) XP").foregroundStyle(IBColors.success) }
            }
            .foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !scope.isEmpty {
                        Text("Topics").font(.headline)
                        Text(scope)
                    }
                    if let notes, !notes.isEmpty {
                        Text("Notes").font(.headline).padding(.top, 6)
                        Text(notes)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(width: 540, height: 410)
    }

    // MARK: - Empty State
    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer().frame(height: 20)

            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 40, weight: .ultraLight))
                .foregroundStyle(.tertiary)

            Text("No study sessions yet")
                .font(.system(size: 16, weight: .semibold))

            Text("Create your first session. Pick a subject and topic,\nthen ARIA will build a personalised study plan.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)

            Button {
                presentedSheet = .newSession(nil)
                IBHaptics.medium()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("Create First Session")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)

            Spacer().frame(height: 20)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.secondary.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [6]))
        )
    }

    private func retentionBadge(_ percent: Int) -> some View {
        let color: Color = percent >= 80 ? IBColors.success : percent >= 50 ? IBColors.warning : IBColors.danger
        return Text("\(percent)%")
            .font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.1)))
            .foregroundStyle(color)
    }

    private func openPlan(_ plan: StudyPlan) {
        presentedSheet = .destination(for: plan, sessions: recentSessions)
        IBHaptics.light()
    }

    private func deletePlan(_ plan: StudyPlan) {
        context.delete(plan)
        do {
            try context.save()
        } catch {
            context.insert(plan)
            return
        }
        IBHaptics.medium()
    }

    private func subject(for plan: StudyPlan) -> Subject? {
        subjects.first(where: { $0.name == plan.subjectName })
    }

    private func subject(named name: String) -> Subject? {
        subjects.first(where: { $0.name == name })
    }
}
