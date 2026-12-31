import SwiftUI

/// Refined, quiet 12-week activity heatmap matching Aimo's emerald palette.
/// Conforms to `Equatable` so unrelated AppCoordinator mutations never recompute the 84-cell grid.
struct ActivityHeatmapView: View, Equatable {
    let stats: ActivityStats?
    var selectedDate: Date?
    var onSelectDate: ((Date?) -> Void)?

    static func == (lhs: ActivityHeatmapView, rhs: ActivityHeatmapView) -> Bool {
        lhs.stats == rhs.stats && lhs.selectedDate == rhs.selectedDate
    }

    private let weeks = 12
    private let daysPerWeek = 7
    private let cellSize: CGFloat = 10.5
    private let cellGap: CGFloat = 3

    private var countByDay: [String: Int] {
        var map: [String: Int] = [:]
        for item in stats?.items ?? [] {
            map[item.date] = item.count
        }
        return map
    }

    private var gridDays: [(date: Date, key: String, count: Int)] {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        let totalDays = weeks * daysPerWeek
        let counts = countByDay
        return (0..<totalDays).reversed().compactMap { offset -> (Date, String, Int)? in
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = AimoDateFormat.dayKey(day)
            return (day, key, counts[key] ?? 0)
        }
    }

    var body: some View {
        let days = gridDays
        let totalCount = days.reduce(0) { $0 + $1.count }
        let selectedKey = selectedDate.map { AimoDateFormat.dayKey($0) }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("近 12 周记录")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Text("\(totalCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }

            HStack(spacing: cellGap) {
                ForEach(0..<weeks, id: \.self) { week in
                    VStack(spacing: cellGap) {
                        ForEach(0..<daysPerWeek, id: \.self) { row in
                            let index = week * daysPerWeek + row
                            if index < days.count {
                                let entry = days[index]
                                let isSelected = selectedKey == entry.key
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(fillColor(for: entry.count))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                            .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 1.5)
                                    )
                                    .frame(width: cellSize, height: cellSize)
                                    .help("\(entry.key)：\(entry.count) 条笔记")
                                    .onTapGesture {
                                        onSelectDate?(isSelected ? nil : entry.date)
                                    }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(11)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func fillColor(for count: Int) -> Color {
        switch count {
        case ...0: Theme.subtleSurface
        case 1: Theme.accent.opacity(0.24)
        case 2...3: Theme.accent.opacity(0.48)
        case 4...6: Theme.accent.opacity(0.74)
        default: Theme.accent
        }
    }
}
