import AppKit
import SwiftUI

/// The standard SwiftUI date field is minute-granular. Use one native
/// control for the whole timestamp so changing the day keeps the seconds.
struct TimestampField: NSViewRepresentable {
    @Binding var date: Date
    var timeZone: TimeZone = .current

    func makeCoordinator() -> Coordinator { Coordinator($date) }

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        picker.timeZone = timeZone
        picker.dateValue = date
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.change(_:))
        picker.setAccessibilityLabel("Date and Time")
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.date = $date
        if picker.timeZone != timeZone { picker.timeZone = timeZone }
        if picker.dateValue != date { picker.dateValue = date }
    }

    @MainActor final class Coordinator: NSObject {
        var date: Binding<Date>
        init(_ date: Binding<Date>) { self.date = date }
        @objc func change(_ picker: NSDatePicker) { date.wrappedValue = picker.dateValue }
    }
}
