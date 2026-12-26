import SwiftUI

/// When each weekly limit starts again, on a line of days.
struct WeekCard: View {
    private static let badge: CGFloat = 22
    private static let rowHeight: CGFloat = 27
    /// The panel width without the two paddings.
    private static let lineWidth: CGFloat = 328

    /// Two or more.
    let resets: [PanelFacts.WeekReset]
    let infos: [AccountInfo]
    let now: Date

    @Environment(\.panelTheme) private var theme

    private var placed: [(info: AccountInfo, date: Date)] {
        resets.compactMap { reset in infos.first { $0.id == reset.id }.map { ($0, reset.date) } }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        let entries = placed
        let days = PanelFacts.weekDays(resets, now: now)
        let marks = PanelFacts.weekMarks(entries.map { PanelFacts.weekPosition($0.date, now: now, days: days) },
                                         width: Self.lineWidth, size: Self.badge, gap: 4)
        let rows = 1 + (marks.map(\.row).max() ?? 0)
        let dayWidth = Self.lineWidth / CGFloat(days)
        VStack(alignment: .leading, spacing: 9) {
            Text("When each week starts again")
                .font(.system(size: 12, weight: .semibold))
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(theme.track.color)
                    .frame(width: Self.lineWidth, height: 3)
                    .offset(y: Self.badge / 2)
                ForEach(0..<days, id: \.self) { day in
                    Text(dayName(day))
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.dim.color)
                        .lineLimit(1)
                        .frame(width: dayWidth)
                        .offset(x: CGFloat(day) * dayWidth, y: CGFloat(rows) * Self.rowHeight + 1)
                }
                ForEach(Array(zip(entries, marks)), id: \.0.info.id) { entry, mark in
                    Badge(label: entry.info.badge, tint: entry.info.tint, size: Self.badge)
                        // A ring of the background, so that a badge stands clear of the line.
                        .overlay(RoundedRectangle(cornerRadius: 6.4, style: .continuous)
                            .stroke(theme.background.color, lineWidth: 2.5)
                            .padding(-1.2))
                        .help(spoken(entry.info, entry.date))
                        .offset(x: mark.x - Self.badge / 2, y: 1.5 + CGFloat(mark.row) * Self.rowHeight)
                }
            }
            .frame(width: Self.lineWidth, height: CGFloat(rows) * Self.rowHeight + 15, alignment: .topLeading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(theme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((["When each week starts again"] + entries.map { spoken($0.info, $0.date) })
            .joined(separator: ". "))
    }

    private func spoken(_ info: AccountInfo, _ date: Date) -> String {
        "\(info.account.name): resets \(PanelFacts.dayTime(date))"
    }

    private func dayName(_ day: Int) -> String {
        guard day > 0, let date = Calendar.current.date(byAdding: .day, value: day, to: now) else { return "Today" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
}
