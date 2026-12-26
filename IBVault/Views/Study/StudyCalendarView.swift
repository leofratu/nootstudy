import SwiftUI
import SwiftData

/// A stable week board for study planning. It deliberately avoids invisible
/// timeline hit targets: every day has one visible scheduling action and every
/// plan has one predictable tap target.
struct StudyCalendarView: View {
    enum Mode { case month, week, upcoming }

    let now: Date
    let plans: [StudyPlan]
    let remainingToday: Int
    let upcoming: [StudyPlan]
    let mode: Mode
    let sessions: [StudySession]
    @Binding var selectedDay: Date?
    let onTapPlan: (StudyPlan) -> Void
    let onDeletePlan: ((StudyPlan) -> Void)?
    let onSchedule: ((Date) -> Void)?

    @State private var selectedWeekOffset = 0
    @State private var monthAnchor: Date?

    private var week: DateInterval {
        Self.week(containing: now, offset: selectedWeekOffset)
    }

    static func week(containing date: Date, offset: Int = 0, calendar: Calendar = IBLocalClock.calendar) -> DateInterval {
        var mondayCalendar = calendar
        mondayCalendar.firstWeekday = 2
        let target = mondayCalendar.date(byAdding: .weekOfYear, value: offset, to: date) ?? date
        return mondayCalendar.dateInterval(of: .weekOfYear, for: target) ?? DateInterval(start: target, duration: 0)
    }

    private var weekDays: [Date] {
        (0..<7).compactMap { IBLocalClock.calendar.date(byAdding: .day, value: $0, to: week.start) }
    }

    private var weekPlans: [StudyPlan] {
        let interval = week
        return plans.filter { $0.scheduledDate >= interval.start && $0.scheduledDate < interval.end }
    }

    private var totalMinutes: Int { weekPlans.reduce(0) { $0 + $1.durationMinutes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if mode == .month {
                monthView
            } else if mode == .upcoming {
                if upcoming.isEmpty {
                    Text("No upcoming sessions.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(28)
                }
                ForEach(upcoming) { plan in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.scheduledDate, format: .dateTime.weekday().day().month().year())
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 10)
                        planBlock(plan)
                    }
                    .padding(10)
                    if plan.id != upcoming.last?.id { Divider() }
                }
            } else {
                header
                Divider()
                ForEach(weekDays, id: \.self) { day in
                    dayRow(day)
                    if day != weekDays.last { Divider().padding(.leading, 80) }
                }
            }
        }
        .background(IBColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    static func monthGrid(containing date: Date, calendar: Calendar = IBLocalClock.calendar) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let last = calendar.date(byAdding: .day, value: -1, to: month.end) else { return [] }
        let start = week(containing: month.start, calendar: calendar).start
        let end = week(containing: last, calendar: calendar).end
        let count = calendar.dateComponents([.day], from: start, to: end).day ?? 0
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var monthView: some View {
        let calendar = IBLocalClock.calendar
        let anchor = monthAnchor ?? now
        let dates = Self.monthGrid(containing: anchor)
        let logs = Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.startDate) }
        let scheduled = Set(plans.filter { !$0.isCompleted }.map { calendar.startOfDay(for: $0.scheduledDate) })
        let focus = selectedDay ?? now
        return VStack(spacing: 0) {
            HStack {
                Text(anchor, format: .dateTime.month(.wide).year()).font(.title3.bold())
                Spacer()
                Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous month")
                Button("Today") { monthAnchor = nil; selectedDay = calendar.startOfDay(for: now) }
                Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next month")
            }
            .padding(16)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(dates.prefix(7).indices, id: \.self) { index in
                    Text(dates[index], format: .dateTime.weekday(.abbreviated))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.bottom, 4)
                }
                ForEach(dates, id: \.self) { date in
                    monthCell(date, logs: logs[date] ?? [], scheduled: scheduled.contains(date))
                }
            }
            .padding(.horizontal, 12)
            HStack(spacing: 6) {
                Circle().fill(IBColors.accent).frame(width: 7, height: 7)
                Text("Time studied")
                Circle().fill(IBColors.warning).frame(width: 7, height: 7).padding(.leading, 10)
                Text("Scheduled")
                Spacer()
            }
            .font(.caption).foregroundStyle(.secondary).padding(16)
            if calendar.isDate(focus, equalTo: anchor, toGranularity: .month) {
                Divider()
                dayRow(focus)
            }
        }
    }

    private func moveMonth(_ offset: Int) {
        let calendar = IBLocalClock.calendar
        let start = calendar.dateInterval(of: .month, for: monthAnchor ?? now)?.start ?? now
        monthAnchor = calendar.date(byAdding: .month, value: offset, to: start)
        selectedDay = nil
    }

    private func monthCell(_ date: Date, logs: [StudySession], scheduled: Bool) -> some View {
        let calendar = IBLocalClock.calendar
        let selected = selectedDay == date
        let today = calendar.isDate(date, inSameDayAs: now)
        let inMonth = calendar.isDate(date, equalTo: monthAnchor ?? now, toGranularity: .month)
        let minutes = Int(logs.reduce(0) { $0 + max(0, $1.duration) } / 60)
        let duration = logs.isEmpty ? "" : (minutes == 0 ? "<1m" : Self.formatMinutes(minutes))
        let shape = RoundedRectangle(cornerRadius: 9)
        return Button {
            selectedDay = selected ? nil : date
            if !inMonth { monthAnchor = date }
        } label: {
            VStack(spacing: 3) {
                Text(date, format: .dateTime.day())
                    .font(.body.weight(today || !logs.isEmpty ? .bold : .regular))
                    .foregroundStyle(selected ? .white : (inMonth ? IBColors.ink : IBColors.inkTertiary))
                Text(duration).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(selected ? .white : IBColors.accent)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(selected ? IBColors.accentFill : logs.isEmpty ? Color.clear : IBColors.accent.opacity(0.10), in: shape)
            .overlay { if today { shape.strokeBorder(IBColors.accent, lineWidth: 1.5) } }
            .overlay(alignment: .topTrailing) {
                if scheduled { Circle().fill(IBColors.warning).frame(width: 6, height: 6).padding(5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(date: .long, time: .omitted)), \(logs.count) logged, \(duration)\(scheduled ? ", scheduled" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(weekRange).font(.headline)
                Text("\(weekPlans.count) \(weekPlans.count == 1 ? "session" : "sessions")  ·  \(Self.formatMinutes(totalMinutes)) planned")
                    .font(.caption).foregroundStyle(IBColors.inkSecondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Button { withAnimation(.snappy) { selectedWeekOffset -= 1 } } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Previous week")

                Button("Today") { withAnimation(.snappy) { selectedWeekOffset = 0 } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(IBColors.accent)

                Button { withAnimation(.snappy) { selectedWeekOffset += 1 } } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Next week")
            }
        }
        .padding(14)
    }

    private func dayRow(_ day: Date) -> some View {
        let isToday = IBLocalClock.calendar.isDate(day, inSameDayAs: now)
        let dayPlans = plans.filter { IBLocalClock.calendar.isDate($0.scheduledDate, inSameDayAs: day) }
            .sorted { $0.scheduledDate < $1.scheduledDate }

        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isToday ? IBColors.accent : IBColors.inkSecondary)
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 18, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isToday ? IBColors.accent : IBColors.ink)
            }
            .frame(width: 54, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                if isToday && remainingToday > 0 {
                    Text("\(remainingToday) left today").font(.caption.bold()).foregroundStyle(IBColors.accent).padding(.leading, 10)
                }
                if dayPlans.isEmpty && mode == .month {
                    Text("No plans for this day").font(.callout).foregroundStyle(.secondary)
                } else if dayPlans.isEmpty {
                    Text(isToday ? "Nothing scheduled" : "")
                        .font(.callout)
                        .foregroundStyle(IBColors.inkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                } else {
                    ForEach(dayPlans) { plan in
                        planBlock(plan)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let onSchedule {
                Button {
                    onSchedule(defaultScheduleDate(on: day))
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(IBColors.inkSecondary)
                .help("Schedule a study block on this day")
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 14)
        .background(
            Rectangle()
                .fill(isToday ? IBColors.accent.opacity(0.06) : Color.clear)
        )
    }

    private func planBlock(_ plan: StudyPlan) -> some View {
        return Button { onTapPlan(plan) } label: {
            HStack(spacing: 10) {
                Capsule()
                    .fill(IBColors.subjectColor(for: plan.subjectName))
                    .frame(width: 4, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.subjectName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(IBColors.ink)
                        .lineLimit(1)
                    Text(plan.selectionSummary)
                        .font(.caption)
                        .foregroundStyle(IBColors.inkSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(plan.isActive ? "Now" : timeLabel(plan.scheduledDate))
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text(Self.formatMinutes(plan.durationMinutes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(IBColors.inkSecondary)
                    if plan.isCompleted {
                        Label("Completed", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(IBColors.success)
                    }
                }
                .fixedSize()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(IBColors.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .hoverHighlight()
        }
        .buttonStyle(IBPressStyle())
        .help(plan.selectionSummary)
        .accessibilityValue(plan.isCompleted ? "Completed" : "Scheduled")
        .contextMenu {
            if let onDeletePlan {
                Button(role: .destructive) { onDeletePlan(plan) } label: {
                    Label("Delete block", systemImage: "trash")
                }
            }
        }
        .accessibilityLabel("\(plan.subjectName), \(plan.durationMinutes) minutes, \(plan.scheduleLabel)")
    }

    private var weekRange: String {
        let formatter = IBLocalClock.formatter(dateFormat: "d MMM")
        return "\(formatter.string(from: week.start)) - \(formatter.string(from: weekDays.last ?? week.start))"
    }

    private func defaultScheduleDate(on day: Date) -> Date {
        let calendar = IBLocalClock.calendar
        let candidate = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: day) ?? day
        if calendar.isDate(day, inSameDayAs: now), candidate < now {
            return IBLocalClock.nextQuarterHour()
        }
        return candidate
    }

    private func timeLabel(_ date: Date) -> String {
        IBLocalClock.formatter(dateFormat: "HH:mm").string(from: date)
    }

    static func formatMinutes(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return "\(remainder)m" }
        if remainder == 0 { return "\(hours)h" }
        return "\(hours)h \(remainder)m"
    }

}

// Retained as a pure compatibility helper for restored backups/tests that still
// reason about the former timeline geometry. The week board no longer depends
// on pixel offsets for interaction.
nonisolated enum CalendarTimelineLayout: Sendable {
    static func offset(hour: Int, minute: Int, firstHour: Int, hourHeight: CGFloat) -> CGFloat {
        let clampedMinute = min(max(minute, 0), 59)
        return (CGFloat(hour - firstHour) + CGFloat(clampedMinute) / 60) * hourHeight
    }

    static func blockHeight(durationMinutes: Int, hourHeight: CGFloat) -> CGFloat {
        max(CGFloat(max(durationMinutes, 0)) / 60 * hourHeight, 48)
    }
}
