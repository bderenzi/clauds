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

    private typealias Entry = (info: AccountInfo, date: Date)

    private var placed: [Entry] {
        resets.compactMap { reset in infos.first { $0.id == reset.id }.map { ($0, reset.date) } }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        let entries = placed
        let days = PanelFacts.weekDays(resets, now: now)
        let marks = PanelFacts.weekMarks(entries.map { PanelFacts.weekPosition($0.date, now: now, days: days) },
                                         width: Self.lineWidth, size: Self.badge, gap: 4)
        let rows = 1 + (marks.map(\.row).max() ?? 0)
        VStack(alignment: .leading, spacing: 9) {
            Text("When each week starts again")
                .font(.system(size: 12, weight: .semibold))
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(theme.track.color)
                    .frame(width: Self.lineWidth, height: 3)
                    .offset(y: Self.badge / 2)
                ForEach(0..<days, id: \.self) { day in
                    dayLabel(day, of: days, below: rows)
                }
                ForEach(Array(zip(entries, marks)), id: \.0.info.id) { entry, mark in
                    badge(entry, x: mark.x, row: mark.row)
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

    // The parts of the line have their own functions: the compiler of Xcode 16 gives up on one long body.

    private func dayLabel(_ day: Int, of days: Int, below rows: Int) -> some View {
        let width = Self.lineWidth / CGFloat(days)
        return Text(dayName(day))
            .font(.system(size: 10.5))
            .foregroundStyle(theme.dim.color)
            .lineLimit(1)
            .frame(width: width)
            .offset(x: CGFloat(day) * width, y: CGFloat(rows) * Self.rowHeight + 1)
    }

    private func badge(_ entry: Entry, x: CGFloat, row: Int) -> some View {
        Badge(label: entry.info.badge, tint: entry.info.tint, size: Self.badge)
            // A ring of the background, so that a badge stands clear of the line.
            .overlay(RoundedRectangle(cornerRadius: 6.4, style: .continuous)
                .stroke(theme.background.color, lineWidth: 2.5)
                .padding(-1.2))
            .help(spoken(entry.info, entry.date))
            .offset(x: x - Self.badge / 2, y: 1.5 + CGFloat(row) * Self.rowHeight)
    }

    private func spoken(_ info: AccountInfo, _ date: Date) -> String {
        "\(info.account.name): resets \(PanelFacts.dayTime(date))"
    }

    private func dayName(_ day: Int) -> String {
        guard day > 0, let date = Calendar.current.date(byAdding: .day, value: day, to: now) else { return "Today" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
}
