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
    @State private var search = ""
    @State private var mode = StudyCalendarView.Mode.month
    @State private var selectedDay: Date?

    struct WeekSummary {
        let days: [Date]
        let minutes: [Int]
        let count: Int
        let xp: Int

        init(sessions: [StudySession], now: Date, calendar: Calendar = IBLocalClock.calendar) {
            let start = StudyCalendarView.week(containing: now, calendar: calendar).start
            let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            let logged = sessions.filter { $0.startDate >= start && $0.startDate <= now }
            days = dates
            minutes = dates.map { day in
                let daily = logged.filter { calendar.isDate($0.startDate, inSameDayAs: day) }
                return Int(daily.reduce(0) { $0 + max(0, $1.duration) } / 60)
            }
            count = logged.count
            xp = logged.reduce(0) { $0 + $1.xpEarned }
        }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let wide = proxy.size.width >= 940
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack {
                            Text("Study sessions").font(.system(size: 29, weight: .bold))
                            Spacer()
                            Button {
                                presentedSheet = .newSession(nil)
                                IBHaptics.medium()
                            } label: {
                                Label("New session", systemImage: "plus")
                                    .font(.headline).padding(.horizontal, 14).padding(.vertical, 9)
                                    .foregroundStyle(.white)
                                    .background(IBColors.accentFill, in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("n", modifiers: .command)
                        }
                        weeklyOverview(compact: proxy.size.width < 650)
                        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                                          : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
                        layout {
                            agenda
                            recentSessionsSection.frame(width: wide ? min(430, proxy.size.width * 0.38) : nil)
                        }
                    }
                    .frame(maxWidth: 1240)
                    .padding(proxy.size.width < 650 ? 16 : 26)
                    .frame(maxWidth: .infinity)
                }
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

    private func weeklyOverview(compact: Bool) -> some View {
        let stats = WeekSummary(sessions: recentSessions, now: now)
        let total = stats.minutes.reduce(0, +)
        let peak = max(1, stats.minutes.max() ?? 0)
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                             : AnyLayout(HStackLayout(spacing: 30))
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("THIS WEEK").font(.caption.bold()).tracking(1.6)
                Text(total >= 60 ? "\(total / 60)h \(total % 60)m" : "\(total) min")
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                Text("\(stats.count) \(stats.count == 1 ? "session" : "sessions")  ·  \(stats.xp) XP")
                    .font(.callout.weight(.medium))
            }
            .fixedSize()
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(stats.days.indices, id: \.self) { index in
                    let date = stats.days[index]
                    let value = stats.minutes[index]
                    let today = IBLocalClock.calendar.isDate(date, inSameDayAs: now)
                    VStack(spacing: 5) {
                        Text(value > 0 ? "\(value)m" : "").font(.caption.monospacedDigit())
                        RoundedRectangle(cornerRadius: 4)
                            .fill(value > 0 ? Color.white : Color.white.opacity(0.26))
                            .frame(maxWidth: 30)
                            .frame(height: max(3, 56 * CGFloat(value) / CGFloat(peak)))
                        Text(date, format: .dateTime.weekday(.abbreviated))
                            .font(.caption.weight(today ? .bold : .regular))
                            .underline(today)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide))), \(value) minutes")
                }
            }
            .frame(height: 102, alignment: .bottom)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 16 : 26)
        .padding(.vertical, 18)
        .background(LinearGradient(colors: [Color(red: 0.10, green: 0.17, blue: 0.43), Color(red: 0.14, green: 0.28, blue: 0.78)],
                                   startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16))
    }

    private var agenda: some View {
        let plans = allPlans.filter { !$0.isFollowUpReview }
        let upcoming = plans.filter { $0.isUpcoming || $0.isActive }
        let today = plans.filter { !$0.isCompleted && IBLocalClock.calendar.isDate($0.scheduledDate, inSameDayAs: now) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Calendar").font(.title2.bold())
                Spacer()
                Picker("Schedule", selection: $mode) {
                    Text("Month").tag(StudyCalendarView.Mode.month)
                    Text("Week").tag(StudyCalendarView.Mode.week)
                    Text("Upcoming (\(upcoming.count))").tag(StudyCalendarView.Mode.upcoming)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .onChange(of: mode) { _, _ in selectedDay = nil }
            }
            StudyCalendarView(now: now, plans: plans, remainingToday: today.count,
                              upcoming: upcoming, mode: mode, sessions: recentSessions, selectedDay: $selectedDay) { plan in
                openPlan(plan)
            } onDeletePlan: { plan in
                planPendingDeletion = plan
            } onSchedule: { date in
                presentedSheet = .newSession(date)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var matches: [StudySession] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let dated = selectedDay.map { day in
            recentSessions.filter { IBLocalClock.calendar.isDate($0.startDate, inSameDayAs: day) }
        } ?? recentSessions
        guard !term.isEmpty else { return dated }
        return dated.filter {
            $0.subjectName.localizedStandardContains(term) || $0.scopeSummary.localizedStandardContains(term)
                || ($0.notes?.localizedStandardContains(term) ?? false)
        }
    }

    private var recentSessionsSection: some View {
        let results = matches
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Past sessions").font(.title2.bold())
                Spacer()
                if let selectedDay {
                    Button { self.selectedDay = nil } label: {
                        Label(selectedDay.formatted(.dateTime.day().month().year()), systemImage: "xmark.circle.fill")
                    }.help("Show all dates")
                }
            }
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search subjects, topics or notes", text: $search).textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(14)
                Divider()
                if !results.isEmpty {
                    HStack {
                        Text("\(results.count) \(results.count == 1 ? "session" : "sessions")")
                        Spacer()
                        Text("\(StudyCalendarView.formatMinutes(Int(results.reduce(0) { $0 + max(0, $1.duration) } / 60)))  ·  \(results.reduce(0) { $0 + $1.xpEarned }) XP")
                    }
                    .font(.callout.weight(.medium)).foregroundStyle(IBColors.inkSecondary)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(IBColors.surfaceRaised)
                }
                if results.isEmpty {
                    Text(recentSessions.isEmpty ? "Logged sessions will appear here." : "No matching sessions.")
                        .foregroundStyle(.secondary).padding(24)
                }
                LazyVStack(spacing: 0) {
                    ForEach(results, id: \.id) { session in
                        historyRow(session)
                        if session.id != results.last?.id { Divider().padding(.leading, 16) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func historyRow(_ session: StudySession) -> some View {
        HStack(spacing: 10) {
            Button {
                presentedSheet = .history(session)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Circle().fill(IBColors.subjectColor(for: session.subjectName)).frame(width: 8, height: 8)
                        Text(session.subjectName).font(.headline).lineLimit(1)
                        Spacer(minLength: 0)
                        if session.xpEarned > 0 {
                            Text("+\(session.xpEarned) XP").font(.caption.bold()).foregroundStyle(IBColors.accent)
                        }
                    }
                    if !session.scopeSummary.isEmpty {
                        Text(session.scopeSummary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                    HStack(spacing: 6) {
                        Text(session.startDate, format: .dateTime.day().month().hour().minute())
                        Text("·")
                        Text(session.durationFormatted)
                        if session.cardsReviewed > 0 {
                            Label("\(session.cardsReviewed)", systemImage: "square.stack")
                            retentionBadge(session.retentionPercent)
                        }
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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
