import AppKit
import SwiftUI

/// An hour-and-minute field with a stepper. SwiftUI's `DatePicker` pins the control to
/// `NSDatePicker`'s intrinsic width, which clips the trailing AM/PM segment in 12-hour
/// locales, and a surrounding `.frame` can't widen it — so this wraps the AppKit control
/// directly and pads the width it reports.
struct TimeOfDayPicker: NSViewRepresentable {
    @Binding var selection: Date

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = PaddedDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .hourMinute
        picker.dateValue = selection
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.selection = $selection
        if picker.dateValue != selection {
            picker.dateValue = selection
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    final class Coordinator: NSObject {
        var selection: Binding<Date>

        init(selection: Binding<Date>) {
            self.selection = selection
        }

        @objc func changed(_ sender: NSDatePicker) {
            selection.wrappedValue = sender.dateValue
        }
    }

    private final class PaddedDatePicker: NSDatePicker {
        override var intrinsicContentSize: NSSize {
            var size = super.intrinsicContentSize
            size.width += 8
            return size
        }
    }
}
