import SwiftUI
import SwiftData

/// A stable week board for study planning. It deliberately avoids invisible
/// timeline hit targets: every day has one visible scheduling action and every
/// plan has one predictable tap target.
struct StudyCalendarView: View {
    let plans: [StudyPlan]
    let onTapPlan: (StudyPlan) -> Void
    let onDeletePlan: ((StudyPlan) -> Void)?
    let onSchedule: ((Date) -> Void)?

    @State private var selectedWeekOffset = 0
    let now: Date

    init(
        now: Date,
        plans: [StudyPlan],
        onTapPlan: @escaping (StudyPlan) -> Void,
        onDeletePlan: ((StudyPlan) -> Void)? = nil,
        onSchedule: ((Date) -> Void)? = nil
    ) {
        self.now = now
        self.plans = plans
        self.onTapPlan = onTapPlan
        self.onDeletePlan = onDeletePlan
        self.onSchedule = onSchedule
    }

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
            header
            Divider()

            LazyVStack(spacing: 0) {
                ForEach(Array(weekDays.enumerated()), id: \.element) { index, day in
                    dayRow(day)
                    if index < weekDays.count - 1 {
                        Divider().padding(.leading, 86)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(IBColors.surface)
                
        )

    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(IBColors.accent)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Weekly schedule").font(.callout.weight(.bold))
                Text(weekRange).font(.caption).foregroundStyle(IBColors.inkSecondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 14) {
                calendarStat(value: "\(weekPlans.count)", label: weekPlans.count == 1 ? "session" : "sessions")
                calendarStat(value: formatMinutes(totalMinutes), label: "planned")
            }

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

    private func calendarStat(value: String, label: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value).font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(IBColors.ink)
            Text(label).font(.caption2).foregroundStyle(IBColors.inkSecondary)
        }
        .frame(minWidth: 48, alignment: .trailing)
    }

    private func dayRow(_ day: Date) -> some View {
        let isToday = IBLocalClock.calendar.isDate(day, inSameDayAs: now)
        let dayPlans = weekPlans.filter { IBLocalClock.calendar.isDate($0.scheduledDate, inSameDayAs: day) }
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
                if dayPlans.isEmpty {
                    Text(isToday ? "No sessions today" : "")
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
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isToday ? IBColors.accent.opacity(0.06) : Color.clear)
        )
    }

    private func planBlock(_ plan: StudyPlan) -> some View {
        return Button { onTapPlan(plan) } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(IBColors.subjectColor(for: plan.subjectName))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.subjectName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(IBColors.ink)
                        .lineLimit(1)
                    Text(plan.selectionSummary)
                        .font(.caption)
                        .foregroundStyle(IBColors.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(timeLabel(plan.scheduledDate))
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text("\(plan.durationMinutes)m")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(IBColors.inkSecondary)
                }
                if plan.isCompleted {
                    Label("Completed", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .fixedSize()
                        .foregroundStyle(IBColors.success)
                        .help("View completed session")
                }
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

    private func formatMinutes(_ minutes: Int) -> String {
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
