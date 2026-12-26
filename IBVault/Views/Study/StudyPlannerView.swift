import SwiftUI
import SwiftData

struct StudyPlannerView: View {
    enum PresentedSheet: Identifiable {
        case newSession(Date?)
        case topic(Subject, String)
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
            case .topic(let subject, let topic): return "topic-\(subject.id)-\(topic)"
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
    @State var selectedTopic: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection


    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.26) }
    private var reveal: AnyTransition {
        reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6))
    }

    struct UnitCoverage {
        let unit: CurriculumUnit
        let sessions: [StudySession]
        let lastStudied: [String: Date]
        let topicSessions: [String: [StudySession]]

        func topicSummary(for session: StudySession) -> String {
            unit.topics.map(\.name).filter { name in
                topicSessions[name]?.contains { $0.id == session.id } == true
            }.joined(separator: ", ")
        }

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
                    .onChange(of: showingUnits) { _, _ in
                        withAnimation(motion) { reader.scrollTo("plannerTop", anchor: .top) }
                    }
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
                case .topic(let subject, let topic):
                    NewStudySessionView(subject: subject, topic: topic)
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
            HStack(spacing: 24) {
                ForEach([false, true], id: \.self) { units in
                    let active = showingUnits == units
                    Button { showingUnits = units } label: {
                        Label(units ? "Units" : "Schedule", systemImage: units ? "books.vertical" : "calendar")
                            .font(.headline)
                            .foregroundStyle(active ? IBColors.accent : IBColors.inkSecondary)
                            .padding(.bottom, 11)
                            .overlay(alignment: .bottom) {
                                if active {
                                    Capsule().fill(IBColors.accent).frame(height: 3)
                                        .matchedGeometryEffect(id: "tab", in: selection)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
                Spacer()
            }
            .background(alignment: .bottom) { Divider() }
            ForEach(allPlans.filter { !$0.isCompleted && $0.pausedSessionData != nil }) { plan in
                if let saved = plan.pausedSession {
                    Button { openPlan(plan) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(IBColors.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Resume \(plan.subjectName)").font(.headline)
                                Text(plan.selectionSummary).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(saved.timeLabel).monospacedDigit()
                            Image(systemName: "chevron.right")
                        }
                        .padding(16)
                        .surfaceCard()
                    }
                    .buttonStyle(IBPressStyle())
                }
            }
            if !showingUnits { weeklyOverview(compact: width < 650) }
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
            if showingUnits {
                unitBrowser(wide: wide).transition(reveal)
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
        .animation(motion, value: showingUnits)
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
            unitList(units).frame(width: wide ? 302 : nil)
            if let entry = units.first(where: { $0.unit.name == selectedUnit }) ?? units.first {
                unitDetail(entry)
                    .id(entry.unit.name)
                    .transition(reveal)
            }
        }
        .animation(motion, value: selectedUnit)
        .animation(motion, value: selectedSubject)
    }

    private func unitList(_ units: [UnitCoverage]) -> some View {
        let active = units.first { $0.unit.name == selectedUnit } ?? units.first
        let studied = units.reduce(0) { $0 + $1.lastStudied.count }
        let total = units.reduce(0) { $0 + $1.unit.topics.count }
        return VStack(alignment: .leading, spacing: 6) {
            Menu {
                ForEach(subjects.sorted { $0.name < $1.name }) { subject in
                    Button("\(subject.name) \(subject.level)") {
                        selectedSubject = subject.name
                        selectedUnit = nil
                        selectedTopic = nil
                    }
                }
            } label: {
                HStack {
                    Text(currentSubject.map { "\($0.name) \($0.level)" } ?? "Subject")
                        .font(.title3.bold())
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            Text(units.isEmpty ? "No syllabus available" : "\(studied) of \(total) topics studied")
                .font(.callout).foregroundStyle(IBColors.inkSecondary)
                .padding(.horizontal, 10)
            Divider().padding(.vertical, 8)
            ForEach(units, id: \.unit.name) { entry in
                let selected = showingUnits && entry.unit.name == active?.unit.name
                Button {
                    selectedUnit = entry.unit.name
                    selectedTopic = nil
                    showingUnits = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().stroke(IBColors.surfaceHover, lineWidth: 3)
                            Circle().trim(from: 0, to: CGFloat(entry.lastStudied.count) / CGFloat(max(1, entry.unit.topics.count)))
                                .stroke(IBColors.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.unit.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                            Text("\(entry.lastStudied.count) / \(entry.unit.topics.count) topics")
                                .font(.caption.monospacedDigit()).foregroundStyle(IBColors.inkSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.bold()).opacity(selected ? 1 : 0)
                    }
                    .foregroundStyle(selected ? IBColors.accent : IBColors.ink)
                    .padding(12)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 10).fill(IBColors.accent.opacity(0.10))
                                .matchedGeometryEffect(id: "unit", in: selection)
                        }
                    }
                    .contentShape(Rectangle())
                    .hoverHighlight()
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func unitDetail(_ entry: UnitCoverage) -> some View {
        let sessions = selectedTopic.map { entry.topicSessions[$0] ?? [] } ?? entry.sessions
        let remaining = entry.unit.topics.count - entry.lastStudied.count
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.unit.name).font(.system(size: 22, weight: .bold))
                HStack(spacing: 5) {
                    ForEach(entry.unit.topics, id: \.name) { topic in
                        Capsule().fill(entry.lastStudied[topic.name] == nil ? Color.white.opacity(0.23) : Color.white)
                            .frame(height: 6).help(topic.name)
                    }
                }
                Text("\(entry.lastStudied.count) studied   ·   \(remaining) remaining")
                    .font(.callout.weight(.medium))
            }
            .foregroundStyle(.white)
            .padding(20)
            .background(IBGradient.studyHeader, in: RoundedRectangle(cornerRadius: 16))

            VStack(spacing: 0) {
                ForEach(entry.unit.topics, id: \.name) { topic in
                    topicRow(topic, date: entry.lastStudied[topic.name])
                    if topic.name != entry.unit.topics.last?.name { Divider().padding(.leading, 46) }
                }
            }
            .background(IBColors.surface).clipShape(RoundedRectangle(cornerRadius: 14))
            HStack {
                Text("Related sessions").font(.title3.bold())
                Text("\(sessions.count)").foregroundStyle(.secondary)
                Spacer()
                if selectedTopic != nil { Button("All topics") { selectedTopic = nil } }
            }
            if !sessions.isEmpty {
                Text("Time, scores and XP are for each full session.")
                    .font(.callout).foregroundStyle(IBColors.inkSecondary).padding(.top, -8)
            }
            LazyVStack(spacing: 0) {
                if sessions.isEmpty { Text("No sessions logged yet.").foregroundStyle(.secondary).padding() }
                ForEach(sessions, id: \.id) { session in
                    historyRow(session, focus: entry.topicSummary(for: session))
                    if session.id != sessions.last?.id { Divider() }
                }
            }
            .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(motion, value: selectedTopic)
    }

    private func topicRow(_ topic: CurriculumTopic, date: Date?) -> some View {
        let selected = selectedTopic == topic.name
        return VStack(alignment: .leading, spacing: 0) {
            Button { selectedTopic = selected ? nil : topic.name } label: {
                HStack(spacing: 12) {
                    Image(systemName: date == nil ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(date == nil ? IBColors.inkTertiary : IBColors.success)
                        .accessibilityLabel(date == nil ? "Not studied" : "Studied")
                    Text(topic.name).font(.body.weight(.medium))
                    Spacer()
                    if let date {
                        Text(date, format: .dateTime.day().month().year())
                            .font(.callout).foregroundStyle(IBColors.inkSecondary)
                    }
                    Image(systemName: "chevron.right").font(.caption.bold())
                        .rotationEffect(.degrees(selected ? 90 : 0)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .contentShape(Rectangle()).hoverHighlight()
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(topic.subtopics, id: \.self) { subtopic in
                        Text("•  \(subtopic)").foregroundStyle(IBColors.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let subject = currentSubject {
                        Button { presentedSheet = .topic(subject, topic.name) } label: {
                            Label("Plan session", systemImage: "calendar.badge.plus")
                        }
                        .buttonStyle(.borderedProminent).tint(IBColors.accentFill)
                    }
                }
                .padding(.leading, 44).padding(.trailing, 16).padding(.bottom, 14)
                .transition(reveal)
            }
        }
        .background(selected ? IBColors.accent.opacity(0.06) : Color.clear)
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
        .background(IBGradient.studyHeader, in: RoundedRectangle(cornerRadius: 16))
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

    private func historyRow(_ session: StudySession, focus: String? = nil) -> some View {
        SessionHistoryRow(session: session, focus: focus) {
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
    var focus: String? = nil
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
                        Text(focus ?? session.subjectName).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        if focus == nil && session.scopeSummary != session.subjectName && !session.scopeSummary.isEmpty {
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
