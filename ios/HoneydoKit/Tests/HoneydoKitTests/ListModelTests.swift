import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

@MainActor
struct ListModelTests {
  @Test func opensToOnesOwnListAndSwitchesToTheOther() throws {
    try withHousehold(.second) { household, _ in
      try household.receiveSams("Dentist")
      try household.receiveAssigned("Cake")
      let model = opened(household, by: .second)
      #expect(model.titles.map(\.label) == ["My List", "His List"])
      #expect(model.person == .second && model.title == "My List")
      #expect(model.list?.open.map(\.title) == ["Dentist"])
      model.person = .owner
      #expect(model.title == "His List")
      #expect(model.list?.open.map(\.title) == ["Cake"])
      #expect(try model.assigner(of: household.task("Cake")) == "you")
      #expect(try model.assigner(of: household.task("Dentist")) == nil)
    }
  }

  // The title and its menu say "Her" or "His", while the form's menu says the name.
  @Test(arguments: [
    (Person.owner, ["My List", "Her List"], ["Mine", "Sam's"]),
    (.second, ["My List", "His List"], ["Mine", "Alex's"]),
  ])
  func callsTheOtherListByPronounOnlyInItsTitle(
    person: Person,
    titles: [String],
    labels: [String]
  ) {
    let viewer = Viewer(person: person, names: testNames)
    #expect(viewer.titles.map(\.label) == titles)
    #expect(viewer.lists.map(\.label) == labels)
  }

  // Any task opens in the same form, which offers to hide only one's own.
  @Test func opensATaskOnEitherList() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      try household.add("Trash", to: .second)
      try household.receiveAssigned("Cake")
      try household.receiveSams("Dentist")
      let model = opened(household)
      for (title, canBePrivate) in [
        ("Dishes", true), ("Trash", false), ("Cake", false), ("Dentist", false),
      ] {
        try model.open(household.task(title))
        let form = try #require(model.form)
        #expect(!form.isNew && !form.assigns)
        #expect(form.draft.title == title)
        #expect(form.canChooseList, "\(title)")
        #expect(form.canBePrivate == canBePrivate, "\(title)")
        #expect(form.assigner == (title == "Cake" ? "Sam" : nil))
        model.form = nil
      }
      #expect(try model.assigner(of: household.task("Cake")) == "Sam")
    }
  }

  // Moved to one's own list, a task keeps its reminders, assigns nothing, and can be hidden.
  @Test(arguments: [nil, Person.owner])
  func theFormMovesATaskToOnesOwnList(assigner: Person?) throws {
    try withHousehold { household, _ in
      var values: [FieldName: FieldValue] = [
        .due: .integer(milliseconds(noon + hour)), .notifyWhenDue: .bool(true),
      ]
      if let assigner { values[.assignedBy] = .id(assigner.id) }
      try household.receiveSams("Dentist", values)
      let model = opened(household)
      try model.open(household.task("Dentist"))
      let form = try #require(model.form)
      #expect(form.notifyLabel == "Notify Sam")
      form.draft.list = .owner
      #expect(form.notifyLabel == "Notify" && form.draft.notifyWhenDue)
      #expect(!form.assigns && form.canBePrivate)
      form.draft.isPrivate = true
      form.save()
      #expect(model.form == nil)
      let task = try household.task("Dentist")
      #expect(task.list == .owner && task.isPrivate && task.notifyWhenDue)
      #expect(model.assigner(of: task) == nil)
    }
  }

  // Nothing says who did a task that the person whose list it is on did, or an older build.
  @Test func completedNamesWhoeverElseDidATask() throws {
    try withHousehold { household, _ in
      let done: [FieldName: FieldValue] = [.completedAt: .integer(milliseconds(noon))]
      let bySam = done.merging([.completedBy: .id(Person.second.id)]) { $1 }
      try household.receiveAssigned("Cake", bySam)
      try household.receiveAssigned("Ice", done)
      try household.receiveSams("Dentist", bySam)
      try household.receiveSams("Rake")
      try household.add("Dishes")
      let model = opened(household)
      for title in ["Dishes", "Rake"] {
        #expect(try model.completer(of: household.task(title)) == nil)
        try model.setCompleted(household.task(title), true)
      }
      for (title, completer) in [
        ("Cake", "Sam"), ("Ice", nil), ("Dentist", nil), ("Rake", "you"), ("Dishes", nil),
      ] {
        #expect(try model.completer(of: household.task(title)) == completer, "\(title)")
      }
      try model.setCompleted(household.task("Rake"), false)
      #expect(try model.completer(of: household.task("Rake")) == nil)
    }
  }

  // The person tapped its notification.
  @Test func opensATaskByItsIDOnItsOwnList() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Cake")
      try household.add("Trash", to: .second)
      try household.setCompleted(household.task("Cake").id, true)
      let model = opened(household)
      try model.open(household.task("Trash").id)
      #expect(model.form?.draft.title == "Trash")
      #expect(model.person == .second)
      try model.open(household.task("Cake").id)
      #expect(model.form?.draft.title == "Cake")
      #expect(model.person == .owner)

      // What the person has begun to change stays open.
      model.form?.draft.title = "Pie"
      try model.open(household.task("Trash").id)
      #expect(model.form?.draft.title == "Pie")
      #expect(model.person == .owner)
    }
  }

  // Its notification came first, as when the app was closed. Anything the person opens meanwhile
  // takes its place.
  @Test func opensATaskOnceThePhoneHasIt() throws {
    try withHousehold { household, _ in
      let model = opened(household)
      func receive(_ id: UUID, _ title: String) throws {
        let clock = SyncClock(time: 1, counter: 0, phone: UUID())
        let values: [FieldName: FieldValue] = [
          .title: .string(title), .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id),
        ]
        try household.store.receive([
          SyncRecord(type: .task, id: id, fields: values.mapValues { SyncField($0, clock: clock) })
        ])
      }
      let (cake, trash) = (UUID(), UUID())
      model.open(cake)
      #expect(model.form == nil)
      try receive(cake, "Cake")
      // Any change shows what arrived.
      try household.add("Dishes")
      try model.setCompleted(household.task("Dishes"), true)
      #expect(model.form?.draft.title == "Cake")

      model.form = nil
      model.open(trash)
      model.add()
      try receive(trash, "Trash")
      try model.setCompleted(household.task("Dishes"), false)
      #expect(model.form?.isNew == true)

      // One that was open before the tap stays too, once the person has typed in it.
      let rake = UUID()
      model.open(rake)
      model.form?.draft.title = "Gutters"
      try receive(rake, "Rake")
      try model.setCompleted(household.task("Dishes"), true)
      #expect(model.form?.draft.title == "Gutters")
    }
  }

  @Test func aNewTaskStartsOnTheListThatShows() throws {
    try withHousehold { household, _ in
      let model = opened(household)
      model.add()
      let own = try #require(model.form)
      #expect(own.isNew && !own.assigns && own.canBePrivate)
      #expect(!own.canSave && !own.hasChanges)
      own.draft.title = "Dishes"
      #expect(own.canSave && own.hasChanges)
      own.save()
      #expect(model.form == nil)
      #expect(try household.open(.owner) == ["Dishes"])

      model.person = .second
      model.add()
      let other = try #require(model.form)
      #expect(other.assigns && !other.canBePrivate)
      #expect(other.placeLabel == "Sam's")
      other.draft.title = "Trash"
      other.save()
      #expect(try household.open(.second) == ["Trash"])
    }
  }

  // The lists come a moment after the app opens.
  @Test func addsATaskBeforeTheListsAreThere() throws {
    try withHousehold { household, _ in
      let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
      model.add()
      let form = try #require(model.form)
      #expect(model.state == .loading)
      form.draft.title = "Dishes"
      form.save()
      #expect(model.form == nil)
      #expect(try household.open(.owner) == ["Dishes"])
    }
  }

  // A second tap can come before the form opens or closes on screen.
  @Test func aDoubleTapActsOnce() throws {
    try withHousehold { household, _ in
      let model = opened(household)
      model.add()
      let new = try #require(model.form)
      model.add()
      #expect(model.form === new)
      new.draft.title = "Dishes"
      new.save()
      new.save()
      #expect(try household.open(.owner) == ["Dishes"])

      let task = try household.task("Dishes")
      model.open(task)
      let edited = try #require(model.form)
      model.open(task)
      #expect(model.form === edited)
      edited.draft.list = .second
      edited.save()
      edited.save()
      #expect(edited.failure == nil)

      try model.open(household.task("Dishes"))
      let deleted = try #require(model.form)
      deleted.delete()
      deleted.delete()
      #expect(deleted.failure == nil)
      #expect(try household.open(.second).isEmpty)
    }
  }

  // The form stays open, with what the person typed.
  @Test func aFormForATaskThatIsGoneSaysSo() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      let model = opened(household)
      let task = try household.task("Dishes")
      model.open(task)
      let form = try #require(model.form)
      form.draft.title = "All dishes"
      try household.delete(task.id)
      form.save()
      #expect(form.failure == "That task is no longer there.")
      #expect(model.form != nil)
    }
  }

  @Test func theFormDeletesATask() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      let model = opened(household)
      try model.open(household.task("Dishes"))
      model.form?.delete()
      #expect(model.form == nil)
      #expect(try household.open(.owner).isEmpty)
    }
  }

  // A task that is done can't be assigned until it is put back.
  @Test func aCompletedTaskStaysOnItsList() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      let model = opened(household)
      try model.setCompleted(household.task("Dishes"), true)
      try model.open(household.task("Dishes"))
      #expect(model.form?.canChooseList == false)
      #expect(model.form?.canBePrivate == true)
    }
  }

  @Test func voiceOverMovesATaskWhereItCanGo() throws {
    try withHousehold { household, _ in
      for title in ["Three", "Two", "One"] { try household.add(title) }
      let model = opened(household)
      #expect(try model.moves(of: household.task("One")) == [.down, .toBottom])
      #expect(try model.moves(of: household.task("Two")) == [.up, .down, .toTop, .toBottom])
      #expect(try model.moves(of: household.task("Three")) == [.up, .toTop])
      for (move, order) in [
        (Move.down, ["Two", "One", "Three"]), (.toBottom, ["Two", "Three", "One"]),
        (.up, ["Two", "One", "Three"]), (.toTop, ["One", "Two", "Three"]),
      ] {
        try model.move(household.task("One"), move)
        #expect(try household.open(.owner) == order, "\(move)")
      }
      model.person = .second
      #expect(try model.moves(of: household.task("One")).isEmpty)
      for title in ["Dentist", "Rake"] { try household.receiveSams(title) }
      model.timeChanged()
      let below = try household.open(.second)[1]
      try model.move(household.task(below), .up)
      #expect(try household.open(.second).first == below)
    }
  }

  // A drag reports where the task was and which place it goes before, of those on the list as it was.
  @Test func aDragMovesATaskToAnyPlace() throws {
    try withHousehold { household, _ in
      for title in ["Three", "Two", "One"] { try household.add(title) }
      let model = opened(household)
      for (from, to, order) in [
        (0, 3, ["Two", "Three", "One"]), (2, 0, ["One", "Two", "Three"]),
        (1, 1, ["One", "Two", "Three"]), (1, 2, ["One", "Two", "Three"]),
        (0, 2, ["Two", "One", "Three"]),
      ] {
        model.moveTask(at: [from], to: to, among: try #require(model.list?.open))
        #expect(try household.open(.owner) == order, "\(from) to \(to)")
        model.timeChanged()
      }
    }
  }

  // What arrives during a drag shows once the person lets go, so nothing moves under their finger.
  @Test(.timeLimit(.minutes(5))) func aDragHoldsBackWhatArrives() async throws {
    try await withAsyncHousehold { household in
      for title in ["Two", "One"] { try household.add(title) }
      let model = opened(household)
      // Another model shows when a change has arrived.
      let other = opened(household)
      model.setDragging(true)
      try household.receiveAssigned("Cake")
      await until { other.list?.open.count == 3 }
      #expect(model.list?.open.map(\.title) == ["One", "Two"])
      model.setDragging(false)
      await until { model.list?.open.count == 3 }
      #expect(model.list?.open.map(\.title) == ["One", "Two", "Cake"])
    }
  }

  @Test func sortsTheListThatShowsOnceItHasADueDate() throws {
    try withHousehold { household, _ in
      try household.add("Taxes", due: try day("2026-12-31"))
      try household.add("Dishes")
      try household.receiveSams("Dentist")
      let model = opened(household)
      #expect(model.canSort)
      model.person = .second
      #expect(!model.canSort)
      try household.add("Rake", to: .second, due: try day("2026-12-26"))
      try household.add("Gutters", to: .second)
      model.timeChanged()
      #expect(model.canSort)
      model.sortByDue()
      #expect(try household.open(.second) == ["Rake", "Gutters", "Dentist"])
      #expect(try household.open(.owner) == ["Dishes", "Taxes"])
    }
  }

  @Test func marksOpenTasksOverdue() throws {
    try withHousehold { household, _ in
      try household.add("Dishes", due: try day("2026-12-24"))
      try household.add("Taxes", due: try day("2026-12-25"))
      let model = opened(household)
      #expect(try model.isOverdue(household.task("Dishes")))
      #expect(try model.due(household.task("Dishes")) == "Yesterday")
      #expect(try !model.isOverdue(household.task("Taxes")))
      try household.setCompleted(household.task("Dishes").id, true)
      #expect(try !model.isOverdue(household.task("Dishes")))
    }
  }

  // Shows the lists as the app does.
  private func opened(_ household: Household, by person: Person = .owner) -> ListModel {
    let model = ListModel(household: household, viewer: Viewer(person: person, names: testNames))
    model.start()
    return model
  }
}

// The due date and time in the form.
@MainActor
struct DueFormTests {
  @Test func aDueDateStartsTodayAndATimeAtTheNextHour() throws {
    try withHousehold { household, time in
      time.advance(by: 25 * 60)
      let form = form(household)
      let today = try day("2026-12-25")
      #expect(!form.hasDueDate && !form.hasDueTime)
      form.hasDueDate = true
      #expect(form.draft.due == today)
      form.hasDueTime = true
      #expect(form.draft.due == Due(at: noon + hour))
      form.hasDueTime = false
      #expect(form.draft.due == today)
      form.hasDueDate = false
      #expect(form.draft.due == nil)
    }
  }

  @Test func aLaterDayStartsAtNine() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.hasDueDate = true
      form.dueDate = noon + 48 * hour
      let sunday = try day("2026-12-27")
      #expect(form.draft.due == sunday)
      form.hasDueTime = true
      #expect(form.draft.due == Due(at: noon + 45 * hour))
      // Another day keeps the time.
      form.dueDate += 24 * hour
      #expect(form.draft.due == Due(at: noon + 69 * hour))
    }
  }

  @Test func theLastHourOfTheDayStartsBeforeMidnight() throws {
    try withHousehold { household, time in
      time.advance(by: 11.5 * hour)
      let form = form(household)
      form.hasDueDate = true
      form.hasDueTime = true
      #expect(form.draft.due == Due(at: noon + 12 * hour - 60))
    }
  }

  @Test func whenItsDueNeedsADueTimeWhichTurnsItOn() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.hasDueDate = true
      #expect(!form.draft.notifyWhenDue)
      form.hasDueTime = true
      #expect(form.draft.notifyWhenDue)
      form.draft.notifyWhenDue = false
      form.dueDate += hour
      #expect(!form.draft.notifyWhenDue)
      form.hasDueTime = false
      form.hasDueTime = true
      #expect(form.draft.notifyWhenDue)
      form.hasDueDate = false
      #expect(!form.draft.notifyWhenDue)
      #expect(!form.hasChanges)
    }
  }

  // A time that has passed would notify nobody, so the picker offers none but the one the task has.
  @Test func anotherTimeStartsAtTheNextHour() throws {
    try withHousehold { household, time in
      time.advance(by: 90)
      let form = form(household)
      #expect(!form.hasNotifyTime)
      form.hasNotifyTime = true
      #expect(form.draft.notifyAt == milliseconds(noon + hour))
      #expect(form.earliestNotifyTime == noon + 90)
      form.notifyTime += 24 * hour
      #expect(form.draft.notifyAt == milliseconds(noon + 25 * hour))
      form.notifyTime = noon - hour
      #expect(form.earliestNotifyTime == noon - hour)
      form.hasNotifyTime = false
      #expect(!form.hasChanges)
    }
  }

  // Assigning a task back starts with its switches off, and choosing the person's own list again
  // brings back what they were.
  @Test func eachListOfAReturnedTaskKeepsItsSwitches() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned(
        "Cake",
        [
          .due: .integer(milliseconds(noon + hour)), .notifyWhenDue: .bool(true),
          .notifyAt: .integer(milliseconds(noon)),
        ]
      )
      let form = form(household, try household.task("Cake"))
      #expect(form.notifyLabel == "Notify")
      form.draft.list = .second
      #expect(form.assigns)
      #expect(form.notifyLabel == "Notify Sam")
      #expect(!form.draft.notifyWhenDue && form.draft.notifyAt == nil)
      form.hasNotifyTime = true
      form.draft.list = .owner
      #expect(form.draft.notifyWhenDue && form.draft.notifyAt == milliseconds(noon))
      form.draft.list = .second
      #expect(!form.draft.notifyWhenDue && form.draft.notifyAt == milliseconds(noon + hour))
      form.hasNotifyTime = false
      form.draft.list = .owner
      #expect(!form.hasChanges)
    }
  }

  private func form(_ household: Household, _ task: TaskItem? = nil) -> TaskFormModel {
    TaskFormModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      task: task,
      list: .owner
    ) {}
  }
}
