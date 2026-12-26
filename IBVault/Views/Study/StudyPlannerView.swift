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

    @State var showingUnits = false
    @State private var selectedSubject: String?
    @State private var selectedUnit: String?
    @State private var selectedTopic: String?

    struct UnitCoverage {
        let unit: CurriculumUnit
        let sessions: [StudySession]
        let lastStudied: [String: Date]
        let topicSessions: [String: [StudySession]]

        static func overview(subject: Subject, sessions: [StudySession]) -> [Self] {
            let logs = sessions.filter { $0.subjectName == subject.name }.map { session in
                (session, Set(session.selectedTopicNames + session.subunitEvidence.map(\.topicName)))
            }
            return SyllabusSeeder.curriculum(for: subject.name, level: subject.level).map { unit in
                let names = Set(unit.topics.map(\.name))
                var dates: [String: Date] = [:]
                var included: [StudySession] = []
                var byTopic: [String: [StudySession]] = [:]
                for (session, topics) in logs {
                    let matches = names.intersection(topics)
                    guard !matches.isEmpty else { continue }
                    included.append(session)
                    for name in matches {
                        byTopic[name, default: []].append(session)
                        dates[name] = max(dates[name] ?? .distantPast, session.startDate)
                    }
                }
                return Self(unit: unit, sessions: included, lastStudied: dates, topicSessions: byTopic)
            }
        }
    }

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
                ScrollViewReader { reader in
                    ScrollView {
                        plannerContent(width: proxy.size.width, wide: wide)
                    }
                    .onChange(of: showingUnits) { _, _ in reader.scrollTo("plannerTop", anchor: .top) }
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

    private var currentSubject: Subject? {
        subjects.first { $0.name == selectedSubject }
            ?? subjects.first { $0.name == recentSessions.first?.subjectName }
            ?? subjects.sorted { $0.name < $1.name }.first
    }

    private var coverage: [UnitCoverage] {
        guard let subject = currentSubject else { return [] }
        return UnitCoverage.overview(subject: subject, sessions: recentSessions)
    }

    private func plannerContent(width: CGFloat, wide: Bool) -> some View {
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
            Picker("View", selection: $showingUnits) {
                Label("Schedule", systemImage: "calendar").tag(false)
                Label("Units", systemImage: "books.vertical").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            if !showingUnits { weeklyOverview(compact: width < 650) }
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
            if showingUnits {
                unitBrowser(wide: wide)
            } else {
                layout {
                    VStack(alignment: .leading, spacing: 22) {
                        agenda
                        if wide { unitList(coverage) }
                    }
                    recentSessionsSection.frame(width: wide ? min(430, width * 0.38) : nil)
                }
            }
        }
        .frame(maxWidth: 1240)
        .padding(width < 650 ? 16 : 26)
        .id("plannerTop")
        .frame(maxWidth: .infinity)
    }

    private func unitBrowser(wide: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
        let units = coverage
        return layout {
            unitList(units).frame(width: wide ? 370 : nil)
            if let entry = units.first(where: { $0.unit.name == selectedUnit }) ?? units.first {
                unitDetail(entry)
            }
        }
    }

    private func unitList(_ units: [UnitCoverage]) -> some View {
        let active = units.first { $0.unit.name == selectedUnit } ?? units.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Unit overview").font(.title2.bold())
                Spacer()
                Menu {
                    ForEach(subjects.sorted { $0.name < $1.name }) { subject in
                        Button("\(subject.name) \(subject.level)") {
                            selectedSubject = subject.name
                            selectedUnit = nil
                            selectedTopic = nil
                        }
                    }
                } label: {
                    Text(currentSubject.map { "\($0.name) \($0.level)" } ?? "Subject")
                }
                .fixedSize()
            }
            VStack(spacing: 0) {
                if units.isEmpty {
                    Text("No syllabus available for this subject.").padding()
                }
                ForEach(units, id: \.unit.name) { entry in
                    let selected = showingUnits && entry.unit.name == active?.unit.name
                    Button {
                        selectedUnit = entry.unit.name
                        selectedTopic = nil
                        showingUnits = true
                    } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text(entry.unit.name).font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                            HStack(spacing: 3) {
                                ForEach(entry.unit.topics, id: \.name) { topic in
                                    Capsule().fill(entry.lastStudied[topic.name] == nil ? IBColors.surfaceHover : IBColors.accent)
                                        .frame(height: 6).help(topic.name)
                                }
                            }
                            Text("\(entry.lastStudied.count) of \(entry.unit.topics.count) topics studied")
                                .font(.callout).foregroundStyle(IBColors.inkSecondary)
                        }
                        .padding(16)
                        .background(selected ? IBColors.accent.opacity(0.10) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    if entry.unit.name != units.last?.unit.name { Divider() }
                }
            }
            .frame(maxWidth: .infinity)
            .background(IBColors.surface).clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func unitDetail(_ entry: UnitCoverage) -> some View {
        let sessions = selectedTopic.map { entry.topicSessions[$0] ?? [] } ?? entry.sessions
        return VStack(alignment: .leading, spacing: 14) {
            Text(entry.unit.name).font(.title2.bold())
            VStack(spacing: 0) {
                HStack {
                    Text("Topic")
                    Spacer()
                    Text("Last studied")
                }
                .font(.callout.weight(.semibold)).foregroundStyle(IBColors.inkSecondary)
                .padding(.horizontal, 16).padding(.vertical, 10).background(IBColors.surfaceRaised)
                ForEach(entry.unit.topics, id: \.name) { topic in
                    let date = entry.lastStudied[topic.name]
                    let selected = selectedTopic == topic.name
                    Button {
                        selectedTopic = selected ? nil : topic.name
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: date == nil ? "circle" : "checkmark.circle.fill")
                                .foregroundStyle(date == nil ? IBColors.inkTertiary : IBColors.success)
                            Text(topic.name).font(.body.weight(.medium))
                            Spacer()
                            Text(date?.formatted(.dateTime.day().month().year()) ?? "Not logged")
                                .foregroundStyle(IBColors.inkSecondary).fixedSize()
                        }
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .background(selected ? IBColors.accent.opacity(0.10) : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Filter sessions by topic")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    if topic.name != entry.unit.topics.last?.name { Divider().padding(.leading, 40) }
                }
            }
            .background(IBColors.surface).clipShape(RoundedRectangle(cornerRadius: 14))
            HStack {
                Text("Related sessions (\(sessions.count))").font(.title3.bold())
                Spacer()
                if selectedTopic != nil { Button("All topics") { selectedTopic = nil } }
            }.padding(.top, 4)
            LazyVStack(spacing: 0) {
                if sessions.isEmpty { Text("No sessions logged yet.").foregroundStyle(.secondary).padding() }
                ForEach(sessions, id: \.id) { session in
                    historyRow(session)
                    if session.id != sessions.last?.id { Divider() }
                }
            }
            .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        SessionHistoryRow(session: session) {
            presentedSheet = .history(session)
        } revise: {
            presentedSheet = .review(session)
            IBHaptics.light()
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

struct SessionHistoryRow: View {
    let session: StudySession
    let open: () -> Void
    let revise: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 1) {
                        Text(session.startDate, format: .dateTime.month(.abbreviated))
                            .textCase(.uppercase).font(.caption.bold()).foregroundStyle(IBColors.inkSecondary)
                        Text(session.startDate, format: .dateTime.day())
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                    }
                    .frame(minWidth: 42, minHeight: 48)
                    .background(IBColors.surfaceRaised, in: RoundedRectangle(cornerRadius: 9))
                    .fixedSize()

                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.subjectName).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        if session.scopeSummary != session.subjectName && !session.scopeSummary.isEmpty {
                            Text(session.scopeSummary).font(.callout).lineLimit(2)
                                .foregroundStyle(IBColors.inkSecondary)
                        }
                        HStack(spacing: 6) {
                            Text(session.startDate, format: .dateTime.hour().minute())
                            Text("·")
                            Text(session.durationFormatted)
                        }
                        .monospacedDigit().padding(.top, 2)
                        if session.cardsReviewed > 0 {
                            Text("\(session.correctCount) of \(session.cardsReviewed) cards correct (\(session.retentionPercent)%)")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(IBColors.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("View session details")
            VStack(alignment: .trailing, spacing: 12) {
                if session.xpEarned > 0 {
                    Text("+\(session.xpEarned) XP").font(.callout.weight(.semibold))
                        .foregroundStyle(IBColors.inkSecondary)
                }
                Button(action: revise) {
                    HStack(spacing: 4) {
                        Text("Revise")
                        Image(systemName: "arrow.right").font(.caption.bold())
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(IBColors.accent)
                    .padding(.vertical, 6).padding(.horizontal, 9)
                    .background(IBColors.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Revise \(session.subjectName)")
            }
            .fixedSize()
        }
        .padding(16)
    }
}
