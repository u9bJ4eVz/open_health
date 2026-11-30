import SwiftUI

/// One-tap adjacent days, a saved-day rail, and a calendar for larger jumps.
struct HealthDayPicker: View {
    @Binding var date: Date
    let savedDays: [String]
    private var day: String { HealthDisplay.dayKey(date) }
    private var days: [String] { Array(Set(savedDays + [HealthDisplay.dayKey(Date())])).sorted() }
    private func move(_ amount: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: amount, to: date) { date = next }
    }
    private func select(_ key: String) {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
        if let selected = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) {
            date = min(selected, Date())
        }
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("Previous day")
                Spacer(minLength: 0)
                DatePicker("Readings for", selection: $date, in: ...Date(), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.compact).accessibilityIdentifier("vitals-date")
                Spacer(minLength: 0)
                Button { move(1); date = min(date, Date()) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(day >= HealthDisplay.dayKey(Date())).accessibilityLabel("Next day")
            }
        }.padding(8).background(Obs.paper, in: RoundedRectangle(cornerRadius: 22))
    }
}
