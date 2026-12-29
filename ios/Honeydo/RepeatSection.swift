import HoneydoKit
import HoneydoSync
import SwiftUI

// How the form's task repeats, and what that comes to.
struct RepeatSection: View {
  @Bindable var model: TaskFormModel
  @Binding var openPicker: FormPicker?

  var body: some View {
    Section {
      Picker("Repeat", selection: $model.repeats) {
        ForEach(model.repeatChoices, id: \.self) { Text($0.label).tag($0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      if model.repeats != .never { interval }
      if model.repeats == .onSchedule {
        days
        ChoicePicker(label: "If one is missed", selection: $model.missed) {
          ForEach(RepeatRule.Missed.allCases, id: \.self) { Text($0.label).tag($0) }
        }
      }
      if model.repeats == .afterDone { ScheduleRow(model: model) }
    } header: {
      Text("Repeat").foregroundStyle(.muted)
    } footer: {
      VStack(alignment: .leading, spacing: 8) {
        if let summary = model.repeatSummary { Text(summary).foregroundStyle(.muted) }
        if let warning = model.scheduleWarning { Text(warning).foregroundStyle(.danger) }
      }
    }
  }

  @ViewBuilder private var interval: some View {
    PickerRow(
      picker: .repeatInterval,
      label: model.repeats == .afterDone ? "After" : "Every",
      value: Text(model.repeatInterval),
      openPicker: $openPicker
    )
    if openPicker == .repeatInterval {
      HStack(spacing: 0) {
        Picker("How Many", selection: $model.repeatEvery) {
          ForEach(RepeatRule.everyLimits, id: \.self) { Text("\($0)").tag($0) }
        }
        Picker("Unit", selection: $model.repeatUnit) {
          ForEach(RepeatRule.Unit.allCases, id: \.self) { unit in
            Text(unit.name(for: model.repeatEvery)).tag(unit)
          }
        }
        // The wheel keeps the names of the units it doesn't show, so new names need a new one.
        .id(model.repeatEvery == 1)
      }
      .pickerStyle(.wheel)
      .labelsHidden()
    }
  }

  @ViewBuilder private var days: some View {
    switch model.repeatDays {
    case .any: EmptyView()
    case .week: WeekdayPicker(model: model)
    case .month: MonthDayPicker(model: model)
    case .year: yearDates
    }
  }

  @ViewBuilder private var yearDates: some View {
    ForEach(model.yearDays, id: \.self) { date in
      let label = model.label(of: date)
      // LabeledContent would have VoiceOver read the row as one button.
      HStack {
        Text(label)
        Spacer()
        // A schedule keeps at least one.
        if model.yearDays.count > 1 {
          Button("Remove") { model.remove(date) }
            .buttonStyle(.borderless)
            .foregroundStyle(.danger)
            .accessibilityLabel("Remove \(label)")
        }
      }
    }
    Button("Add Date") {
      endEditing()
      openPicker = openPicker == .yearDate ? nil : .yearDate
    }
    if openPicker == .yearDate {
      DatePicker(
        "New Date",
        selection: Binding(
          get: { model.yearDate },
          set: { date in
            model.add(yearDate: date)
            openPicker = nil
          }
        ),
        displayedComponents: .date
      )
      .datePickerStyle(.graphical)
    }
  }
}

// The days of the week in a row, or in as many as large text takes.
private struct WeekdayPicker: View {
  let model: TaskFormModel

  var body: some View {
    DayGrid {
      ForEach(model.weekdays) { day in
        DayButton(
          label: day.letter,
          name: day.name,
          isPicked: model.isPicked(weekday: day.id),
          hasFill: true
        ) { model.toggle(weekday: day.id) }
      }
    }
  }
}

// The days of the month, seven in a row, and its last day beside the 31st.
private struct MonthDayPicker: View {
  let model: TaskFormModel
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    if typeSize.isAccessibilitySize {
      VStack(spacing: 0) {
        DayGrid { ForEach(1...31, id: \.self, content: button) }
        lastDay
      }
    } else {
      Grid(horizontalSpacing: 0, verticalSpacing: 0) {
        ForEach(0..<4) { week in
          GridRow { ForEach(1...7, id: \.self) { button(week * 7 + $0) } }
        }
        GridRow {
          ForEach(29...31, id: \.self, content: button)
          lastDay.gridCellColumns(4)
        }
      }
    }
  }

  private func button(_ day: Int) -> some View {
    DayButton(label: "\(day)", name: "\(day)", isPicked: model.isPicked(monthDay: day)) {
      model.toggle(monthDay: day)
    }
  }

  private var lastDay: some View {
    let day = RepeatRule.Days.lastDay
    return DayButton(
      label: "Last day",
      name: "Last day",
      isPicked: model.isPicked(monthDay: day),
      isWide: true
    ) {
      model.toggle(monthDay: day)
    }
  }
}

// Seven days in a row, or fewer once the text is large.
private struct DayGrid<Days: View>: View {
  @ViewBuilder let days: Days
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric private var width = 40.0

  var body: some View {
    let columns =
      typeSize.isAccessibilitySize
      ? [GridItem(.adaptive(minimum: width), spacing: 0)]
      : Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
    LazyVGrid(columns: columns, spacing: 0) { days }
  }
}

// A day that a schedule can fall on, which a tap picks or takes back.
private struct DayButton: View {
  let label: String
  let name: String
  let isPicked: Bool
  // Whether it shows where it can be tapped before it is picked.
  var hasFill = false
  // Whether it takes the room of several days.
  var isWide = false
  let toggle: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Button(action: toggle) {
      Text(label)
        .font(.callout)
        .foregroundStyle(isPicked ? Color(uiColor: .systemBackground) : .primary)
        .frame(maxWidth: .infinity, minHeight: 36)
        .background(fill, in: shape)
        .padding(.vertical, 4)
        .padding(.horizontal, 3)
        .contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .accessibilityLabel(name)
    .accessibilityAddTraits(isPicked ? .isSelected : [])
  }

  // Large text is wider than a circle of its height.
  private var shape: AnyShape {
    isWide || typeSize.isAccessibilitySize ? AnyShape(.capsule) : AnyShape(.circle)
  }

  private var fill: Color {
    if isPicked { return .accentColor }
    return hasFill ? Color(uiColor: .tertiarySystemFill) : .clear
  }
}
