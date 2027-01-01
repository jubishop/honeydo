import HoneydoKit
import HoneydoSync
import SwiftUI

// The pickers that open beneath their rows, one at a time.
enum FormPicker {
  case startDate
  case startTime
  case dueDate
  case dueTime
  case repeatInterval
  case yearDate
  case notifyDay
  case notifyTime
  case remindInterval
}

// What a section of the form says beneath it: each note that there is, and then a warning.
struct FormFooter: View {
  let notes: [String?]
  var warning: String?

  var body: some View {
    let notes = notes.compactMap(\.self)
    if !notes.isEmpty || warning != nil {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(notes, id: \.self) { Text($0).foregroundStyle(.muted) }
        if let warning { Text(warning).foregroundStyle(.danger) }
      }
    }
  }
}

// A menu of choices or, once the text is large, a row of the form for each beneath the label, since a
// menu's button keeps to one line and would cut a long choice short.
struct ChoicePicker<Choice: Hashable, Choices: View>: View {
  let label: String
  @Binding var selection: Choice
  @ViewBuilder let choices: Choices
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    if typeSize.isAccessibilitySize {
      Picker(selection: $selection) {
        choices
      } label: {
        // In the choices' own color, it would look like one of them.
        Text(label).foregroundStyle(.muted)
      }
      .pickerStyle(.inline)
    } else {
      Picker(label, selection: $selection) { choices }
    }
  }
}

// A row that opens and closes its picker in the form. A compact picker's popover would bring back the
// keyboard as it closes, which can deadlock the app.
struct PickerRow: View {
  let picker: FormPicker
  let label: String
  let value: Text
  @Binding var openPicker: FormPicker?

  var body: some View {
    Button {
      endEditing()
      openPicker = openPicker == picker ? nil : picker
    } label: {
      LabeledContent {
        value.foregroundStyle(Color.accentColor)
      } label: {
        Text(label).foregroundStyle(Color.primary)
      }
    }
  }
}

// The row for the day of a date, with its calendar while that is open.
struct DateRow: View {
  let picker: FormPicker
  @Binding var date: Date
  let dates: ClosedRange<Date>
  @Binding var openPicker: FormPicker?

  var body: some View {
    PickerRow(
      picker: picker,
      label: "Date",
      value: Text(date, format: .dateTime.month().day().year()),
      openPicker: $openPicker
    )
    if openPicker == picker {
      DatePicker("Date", selection: $date, in: dates, displayedComponents: .date)
        .datePickerStyle(.graphical)
    }
  }
}

// The same for its time, with a wheel.
struct TimeRow: View {
  let picker: FormPicker
  @Binding var time: Date
  let times: ClosedRange<Date>
  @Binding var openPicker: FormPicker?

  var body: some View {
    PickerRow(
      picker: picker,
      label: "Time",
      value: Text(time, format: .dateTime.hour().minute()),
      openPicker: $openPicker
    )
    if openPicker == picker {
      DatePicker("Time", selection: $time, in: times, displayedComponents: .hourAndMinute)
        .datePickerStyle(.wheel)
        .labelsHidden()
    }
  }
}

// The row for how often something comes, or how long after another: a number of a unit, with a wheel of each
// while that is open.
struct IntervalRow<Unit: IntervalUnit>: View where Unit.AllCases: RandomAccessCollection {
  let picker: FormPicker
  let label: String
  @Binding var every: Int
  @Binding var unit: Unit
  @Binding var openPicker: FormPicker?

  var body: some View {
    PickerRow(
      picker: picker,
      label: label,
      value: Text(unit.count(every)),
      openPicker: $openPicker
    )
    if openPicker == picker {
      HStack(spacing: 0) {
        Picker("How Many", selection: $every) {
          ForEach(RepeatRule.everyLimits, id: \.self) { Text("\($0)").tag($0) }
        }
        Picker("Unit", selection: $unit) {
          ForEach(Unit.allCases, id: \.self) { unit in
            Text(unit.name(for: every)).tag(unit)
          }
        }
        // The wheel keeps the names of the units it doesn't show, so new names need a new one.
        .id(every == 1)
      }
      .pickerStyle(.wheel)
      .labelsHidden()
    }
  }
}
