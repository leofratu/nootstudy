import SwiftUI
import SwiftData

struct ProfileView: View {
    @Query private var profiles: [UserProfile]
    @Query private var achievements: [Achievement]
    @Query(sort: \StudyActivity.date, order: .reverse) private var activities: [StudyActivity]
    @Query private var tracks: [SubjectTrack]
    @Query private var subjects: [Subject]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var earnedOnly = false
    private var profile: UserProfile? { profiles.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    profileBanner
                    statsGrid
                    rankProgressCard
                    achievementsCard
                    studyHeatmap
                    activityCard
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(IBColors.canvas)
            .navigationTitle("Profile")
        }
    }

    private var profileBanner: some View {
        HStack(spacing: 18) {
            Image(systemName: profile?.achievedStep.rank.symbolName ?? "person.crop.circle.fill")
                .font(.system(size: 32, weight: .medium))
                .frame(width: 68, height: 68)
                .background(.white.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text(profile?.studentName.isEmpty == false ? profile?.studentName ?? "Profile" : "Your profile")
                    .font(.system(size: 26, weight: .bold))
                Text([profile?.achievedStep.displayName, profile?.ibYear.shortLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(.headline)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text((profile?.totalXP ?? 0).formatted())
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                Text("Total XP").font(.callout.weight(.medium))
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(IBGradient.studyHeader, in: RoundedRectangle(cornerRadius: 16))
    }

    private var liveMastery: Double {
        RankLadderView.liveMastery(subjects: subjects, tracks: tracks)
    }

    // MARK: - Rank
    private var rankProgressCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSectionHeader("Rank", symbol: "") { EmptyView() }
            RankLadderView(achieved: profile?.achievedStep ?? RankStep(ordinal: 0), liveMastery: liveMastery)
        }
        .padding(20)
        .surfaceCard()
    }

    private var studyHeatmap: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSectionHeader("Consistency", symbol: "") { EmptyView() }
            HeatmapView(activities: activities)
        }
        .padding(20)
        .surfaceCard()
    }

    // MARK: - Stats
    private var statsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            StudioMetricTile(value: "\(profile?.activeStreak() ?? 0)", label: "Current streak", symbol: "flame.fill")
            StudioMetricTile(value: "\(profile?.longestStreak ?? 0)", label: "Best streak", symbol: "trophy.fill")
            StudioMetricTile(value: "\(profile?.streakFreezes ?? 0)", label: "Streak freezes", symbol: "snowflake")
            StudioMetricTile(value: "\(achievements.filter(\.unlocked).count)", label: "Badges earned", symbol: "medal.fill")
        }
    }

    // MARK: - Achievements
    private var achievementsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Achievements")
                    .font(IBTypography.sectionTitle)
                Spacer()
                Toggle("Earned only", isOn: $earnedOnly).toggleStyle(.switch).controlSize(.small)
                let unlocked = achievements.filter(\.unlocked).count
                Text("\(unlocked)/\(achievements.count)")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }

            let visible = achievements.filter { !earnedOnly || $0.unlocked }.sorted { lhs, rhs in
                if lhs.unlocked != rhs.unlocked { return lhs.unlocked }
                return lhs.title < rhs.title
            }
            if visible.isEmpty {
                HStack {
                    Spacer()
                    Text(earnedOnly ? "No badges earned yet." : "No achievements yet.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                    Spacer()
                }
            } else {
                let columns = [GridItem(.adaptive(minimum: 205, maximum: 330), spacing: 12)]
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(visible, id: \.id) { achievement in
                        HStack(spacing: 8) {
                            Image(systemName: achievement.icon)
                                .foregroundStyle(achievement.unlocked ? IBColors.accent : IBColors.inkTertiary)
                                .font(.title2)
                                .frame(width: 36, height: 36)
                                .background(IBColors.surface, in: Circle())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(achievement.title)
                                    .font(.callout.bold())
                                Text(achievement.desc)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(achievement.unlocked ? IBColors.accent.opacity(0.09) : IBColors.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityValue(achievement.unlocked ? "Earned" : "Locked")
                    }
                }
            }
        }
        .padding(20)
        .surfaceCard()
        .animation(reduceMotion ? nil : IBAnimation.page, value: earnedOnly)
    }

    // MARK: - Recent Activity
    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent activity")
                .font(IBTypography.sectionTitle)

            let recent = Array(activities.prefix(10))
            if recent.isEmpty {
                HStack {
                    Spacer()
                    Text("No study activity recorded yet.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                    Spacer()
                }
            } else {
                ForEach(recent, id: \.id) { activity in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(activity.date, style: .date)
                                .font(.callout)
                            HStack(spacing: 8) {
                                Label("\(activity.cardsReviewed)", systemImage: "square.stack")
                                Label("\(Int(activity.minutesStudied))m", systemImage: "clock")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("+\(activity.xpEarned) XP")
                            .font(.callout.bold())
                            .foregroundStyle(IBColors.accent)
                    }
                    .padding(.vertical, 2)
                    if activity.id != recent.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(20)
        .surfaceCard()
    }
}
