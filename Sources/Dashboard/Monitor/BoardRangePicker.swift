import SwiftUI
import Instrument

struct BoardRange {
    struct Moment {
        var day: String
        var hour, minute: Int

        var text: String { day + String(format: " %02d:%02d", hour, minute) }

        static func now(in zone: TimeZone) -> Self {
            let now = Date()
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            return Self(day: BoardClock.dayKey(now, zone: zone),
                        hour: cal.component(.hour, from: now), minute: cal.component(.minute, from: now))
        }
    }

    let zone: TimeZone
    var start, end: Moment

    init(zone: TimeZone) {
        self.zone = zone
        let day = BoardClock.shifted(Moment.now(in: zone).day, by: -1)
        start = Moment(day: day, hour: 0, minute: 0)
        end = Moment(day: day, hour: 23, minute: 59)
    }

    init?(label: String, zone: TimeZone) {
        func moment(_ text: Substring) -> Moment? {
            guard let match = text.wholeMatch(of: /(\d{4}-\d{2}-\d{2}) (\d{2}):(\d{2})/),
                  let hour = Int(match.2), let minute = Int(match.3) else { return nil }
            return Moment(day: String(match.1), hour: hour, minute: minute)
        }
        let parts = label.split(separator: "–")
        guard parts.count == 2, let start = moment(parts[0]), let end = moment(parts[1]) else { return nil }
        self.zone = zone
        self.start = start
        self.end = end
    }

    var issue: String? {
        if start.text >= end.text { return "结束时间要晚于开始时间" }
        if end.text > Moment.now(in: zone).text { return "结束时间不能晚于现在" }
        return nil
    }

    var label: String? { issue == nil ? start.text + "–" + end.text : nil }
}

struct BoardRangePicker: View {
    @Binding var range: BoardRange
    @State private var pickingEnd = false
    @State private var month: String

    init(range: Binding<BoardRange>) {
        _range = range
        _month = State(initialValue: String(range.wrappedValue.start.day.prefix(7)) + "-01")
    }

    private var today: String { BoardClock.dayKey(zone: range.zone) }
    private var nextMonth: String { String(BoardClock.shifted(month, by: 32).prefix(7)) + "-01" }
    private var days: [String] {
        guard let first = BoardClock.date(from: month) else { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = BoardClock.zone
        let offset = (cal.component(.weekday, from: first) + 5) % 7
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 0
        return Array(repeating: "", count: offset) + (0..<count).map { BoardClock.shifted(month, by: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                time($range.start, end: false)
                Spacer()
                time($range.end, end: true)
            }
            HStack(spacing: 4) {
                ActionButton("", icon: "chevron.left") {
                    month = String(BoardClock.shifted(month, by: -1).prefix(7)) + "-01"
                }.controlID("board-range-prev").accessibilityLabel("上个月")
                Text(String(month.prefix(7)).replacingOccurrences(of: "-", with: " 年 ") + " 月")
                    .ui(12.5, .semibold).monospacedDigit()
                ActionButton("", icon: "chevron.right") { month = nextMonth }
                    .disabled(nextMonth > today).controlID("board-range-next").accessibilityLabel("下个月")
                Spacer()
                ActionButton("昨天") { wholeDay(BoardClock.shifted(today, by: -1)) }.controlID("board-range-yesterday")
                ActionButton("今天") { wholeDay(today) }.controlID("board-range-today")
            }
            let cells = days
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
                    Text($0).ui(11, .regular, Theme.muted).frame(height: 20)
                }
                ForEach(cells.indices, id: \.self) { i in
                    let date = cells[i]
                    if date.isEmpty { Color.clear.frame(height: 25) }
                    else { cell(date) }
                }
            }.controlID("board-range-days")
        }.controlID("board-range-picker")
    }

    private func wholeDay(_ day: String) {
        range.start = .init(day: day, hour: 0, minute: 0)
        range.end = day == today ? .now(in: range.zone) : .init(day: day, hour: 23, minute: 59)
        month = String(day.prefix(7)) + "-01"
        pickingEnd = false
    }

    private func cell(_ day: String) -> some View {
        let endpoint = day == range.start.day || day == range.end.day
        let interior = day > range.start.day && day < range.end.day
        let future = day > today
        return Button {
            if pickingEnd {
                range.end.day = day
                if day == today, range.end.text > BoardRange.Moment.now(in: range.zone).text { range.end = .now(in: range.zone) }
            } else {
                range.start.day = day
                if day > range.end.day { range.end.day = day }
            }
            pickingEnd.toggle()
        } label: {
            Text(String(Int(day.suffix(2)) ?? 0))
                .ui(12, endpoint || interior ? .semibold : .regular,
                    endpoint ? Theme.canvas : future ? Theme.faint : interior ? Theme.series[0] : Theme.ink)
                .monospacedDigit().frame(width: 30, height: 25)
                .insetWell(radius: 7, color: endpoint ? Theme.ink : .clear)
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(future).controlID("board-range-" + day).accessibilityLabel(day)
    }

    private func time(_ moment: Binding<BoardRange.Moment>, end: Bool) -> some View {
        let id = end ? "board-end" : "board-start"
        return HStack(spacing: 0) {
            Button {
                pickingEnd = end
                month = String(moment.wrappedValue.day.prefix(7)) + "-01"
            } label: {
                Text((end ? "至 " : "从 ") + String(moment.wrappedValue.day.suffix(5)))
                    .ui(12, .medium, pickingEnd == end ? Theme.ink : Theme.control)
                    .monospacedDigit().frame(height: 28).contentShape(Rectangle())
                    .overlay(alignment: .bottom) { if pickingEnd == end { Hairline(color: Theme.ink) } }
            }.buttonStyle(.plain).controlID(id + "-day")
            select(moment.hour, count: 24).controlID(id + "-hour")
            Text(":").ui(12, .medium, Theme.control)
            select(moment.minute, count: 60).controlID(id + "-minute")
        }
    }

    private func select(_ item: Binding<Int>, count: Int) -> some View {
        let options = (0..<count).map { SelectOption($0, String(format: "%02d", $0)) }
        return SelectMenu(value: item.wrappedValue, options: options, maxWidth: 46) { item.wrappedValue = $0 }
    }
}
