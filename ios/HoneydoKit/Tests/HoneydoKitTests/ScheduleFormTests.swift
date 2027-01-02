import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let kitchen = "Clean the kitchen"
private let bathroom = "Clean the bathroom"

// The form of a task that schedules another, of the template that comes of it, and the list to pick from.
@MainActor
struct ScheduleFormTests {
  private func opened(_ household: Household) -> ListModel {
    let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
    model.start()
    return model
  }

  // The form of a task or template, once the model shows what was last saved.
  private func form(of task: TaskItem, in model: ListModel) throws -> TaskFormModel {
    model.timeChanged()
    model.form = nil
    model.edit(task)
    return try #require(model.form)
  }

  private func choice(
    _ title: String,
    in form: TaskFormModel
  ) throws -> TaskFormModel.PickChoice {
    let choices = form.pickSections(matching: "").flatMap(\.choices)
    return try #require(choices.first { $0.title == title }, "Nothing to pick is \(title)")
  }

  // Picks a task in the form of another and saves that.
  private func schedule(
    _ title: String,
    after task: TaskItem,
    days: Int = 3,
    in model: ListModel
  ) throws {
    let form = try form(of: task, in: model)
    form.repeats = .afterDone
    (form.repeatEvery, form.repeatUnit) = (days, .day)
    form.pick(try choice(title, in: form).id)
    form.save()
    #expect(model.form == nil && form.failure == nil)
  }

  @Test func saysWhatComesOfIt() throws {
    try withHousehold { household, _ in
      try household.add(bathroom)
      try household.add(kitchen)
      let model = opened(household)
      let form = try form(of: household.task(kitchen), in: model)
      form.repeats = .afterDone
      #expect(form.pickLabel == "This task" && form.picked == nil && form.hasDueDate)
      #expect(form.repeatSummary == "Due 1 week after it's checked off.")
      (form.repeatEvery, form.repeatUnit) = (3, .day)
      form.pick(try choice(bathroom, in: form).id)
      // Repeat needed the due date, which the pick doesn't.
      #expect(form.pickLabel == bathroom && !form.hasDueDate && !form.hasStartDate)
      #expect(
        form.repeatSummary
          == "\(bathroom) starts 3 days after this is checked off. "
          + "Nothing comes after \(bathroom)."
      )
      #expect(form.scheduleWarning == nil && form.linkedPrivacy == nil && form.canSave)
      form.pick(nil)
      #expect(form.hasDueDate && form.repeatSummary == "Due 3 days after it's checked off.")
      form.pick(try choice(bathroom, in: form).id)
      // A schedule needs it as well, and the pick that comes back with the rest doesn't.
      form.repeats = .onSchedule
      #expect(form.hasDueDate && form.picked == nil)
      form.repeats = .afterDone
      #expect(form.pickLabel == bathroom && !form.hasDueDate)
      form.save()

      // The other way around, in the bathroom's template.
      let template = try self.form(of: household.template(bathroom), in: model)
      #expect(template.title == "Edit Template" && !template.canDelete && !template.canSkip)
      #expect(template.repeatChoices == [.never, .afterDone] && template.pickLabel == "Choose")
      #expect(template.schedulers.map(\.wait.fullLabel) == ["Starts 3 days after \(kitchen)"])
      #expect(template.schedulers.map(\.isTemplate) == [false])
      template.repeats = .afterDone
      #expect(!template.canSave)
      (template.repeatEvery, template.repeatUnit) = (3, .day)
      template.pick(try choice(kitchen, in: template).id)
      #expect(
        template.repeatSummary
          == "\(kitchen) starts 3 days after this is checked off. They go around."
      )
      #expect(template.canSave)
      template.save()
      #expect(try household.waiting().count == 2)
      let again = try self.form(of: household.task(kitchen), in: model)
      #expect(again.repeatSummary?.hasSuffix("They go around.") == true)
      #expect(!again.hasChanges)
    }
  }

  // Picking each in the other's entry looks like a circle, but what the templates make schedules nothing.
  @Test func twoEntriesThatPickEachOtherAreNoCircle() throws {
    try withHousehold { household, _ in
      try household.add(bathroom)
      try household.add(kitchen)
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      // Made while the bathroom picks nothing, its template goes on to nothing.
      try schedule(kitchen, after: household.task(bathroom), in: model)
      let form = try form(of: household.task(bathroom), in: model)
      // The kitchen's was made while it picked the bathroom, whose own ends there.
      #expect(form.repeatSummary?.hasSuffix("Nothing comes after \(bathroom).") == true)
      let other = try self.form(of: household.task(kitchen), in: model)
      #expect(other.repeatSummary?.hasSuffix("Nothing comes after \(bathroom).") == true)
    }
  }

  @Test func saysThatARepeatOfItsOwnStays() throws {
    try withHousehold { household, _ in
      try household.add(kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.due) = (bathroom, try day("2026-12-26"))
      draft.repeats = RepeatRule(every: 1, .done(.week), zone: losAngeles.timeZone.identifier)
      try household.add(draft)
      let model = opened(household)
      let form = try form(of: household.task(kitchen), in: model)
      form.repeats = .afterDone
      form.pick(try choice(bathroom, in: form).id)
      #expect(
        form.repeatSummary
          == "\(bathroom) is due 1 week after this is checked off. "
          + "Nothing comes after \(bathroom). What this schedules won't repeat by itself."
      )
    }
  }

  @Test func offersEachTaskOnce() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Wash the car", [.note: .string("With wax\nand a sponge")])
      try household.add("Clean the oven")
      try household.setCompleted(household.task("Clean the oven").id, true)
      try household.add("Hidden", isPrivate: true)
      try household.add("Taxes", note: "Ask Kim", due: day("2026-12-26"))
      try household.add("Trip", start: day("2026-12-28"))
      var project = TaskDraft(list: .owner)
      (project.title, project.isProject) = ("Garden", true)
      try household.add(project)
      var weed = TaskDraft(list: .owner)
      (weed.title, weed.project) = ("Weed", try household.task("Garden").id)
      try household.add(weed)
      try household.add(bathroom)
      try household.add(kitchen)
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      try household.setCompleted(household.task(kitchen).id, true)
      try household.setCompleted(household.task(kitchen).id, false)

      @MainActor func rows(_ form: TaskFormModel, _ search: String = "") -> [String] {
        form.pickSections(matching: search)
          .flatMap { section in
            [section.label] + section.choices.map { "\($0.title) | \($0.detail)" }
          }
      }
      let form = try form(of: household.task(kitchen), in: model)
      #expect(
        rows(form) == [
          "Mine", "\(bathroom) | ", "Garden | Project", "Taxes | Due Tomorrow \u{00B7} Ask Kim",
          "Trip | Starts Mon, Dec 28", "Clean the oven | Completed", "Sam's",
          "Wash the car | With wax",
        ]
      )
      #expect(rows(form, " sponge") == ["Sam's", "Wash the car | With wax"])
      #expect(rows(form, "OVEN") == ["Mine", "Clean the oven | Completed"])
      #expect(rows(form, "Weed").isEmpty)
      // A private one gets only private ones to pick from.
      #expect(form.canBePrivate)
      form.draft.isPrivate = true
      #expect(rows(form) == ["Mine", "Hidden | "])

      // One whose entries are gone is there by its template.
      try household.delete(household.task(bathroom).id)
      let oven = try self.form(of: household.task("Taxes"), in: model)
      #expect(rows(oven).contains("\(bathroom) | Starts 3 days after \(kitchen)"))
      // Its own form doesn't have it.
      let template = try self.form(of: household.template(bathroom), in: model)
      #expect(!rows(template).contains { $0.hasPrefix(bathroom) })
    }
  }

  // Before the last entry that leads to a template lets go of it, the form says so.
  @Test func warnsOfTemplatesThatEnd() throws {
    try withHousehold { household, _ in
      try household.add("Hall")
      try household.add(bathroom)
      try household.add(kitchen)
      var project = TaskDraft(list: .owner)
      (project.title, project.isProject) = ("Spring cleaning", true)
      try household.add(project)
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      try schedule(kitchen, after: household.template(bathroom), in: model)

      let form = try form(of: household.task(kitchen), in: model)
      let both = "The templates for \(kitchen) and \(bathroom) go once you save."
      form.repeats = .never
      #expect(form.scheduleWarning == both)
      form.repeats = .afterDone
      #expect(form.scheduleWarning == nil && !form.hasChanges)
      form.pick(try choice("Hall", in: form).id)
      #expect(form.scheduleWarning == both)
      form.pick(nil)
      #expect(form.scheduleWarning == both)
      form.pick(form.original.picked)
      form.place = .project(try household.task("Spring cleaning").id)
      #expect(form.scheduleWarning == both)

      // The template that lets go of the other ends only that.
      let template = try self.form(of: household.template(bathroom), in: model)
      template.repeats = .never
      #expect(template.scheduleWarning == "The template for \(kitchen) goes once you save.")

      // None ends while another entry leads to it.
      try schedule(bathroom, after: household.task("Hall"), in: model)
      let last = try self.form(of: household.task(kitchen), in: model)
      last.repeats = .never
      #expect(last.scheduleWarning == nil)
    }
  }

  // Its dates count from the day that the wait ends, on which it starts or, with no start, is due.
  @Test func setsATemplatesDatesFromThatDay() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, start: day("2026-12-20"), due: day("2026-12-22"))
      try household.add(kitchen)
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      var form = try form(of: household.template(bathroom), in: model)
      #expect(form.hasStartDate && form.hasDueDate && form.dueDays == 2)
      #expect(form.label(ofDays: 2) == "2 days after" && form.label(ofDays: 0) == "That day")
      form.hasStartTime = true
      form.hasDueTime = true
      form.dueDays = 1
      form.draft.notifyWhenDue = false
      form.remindsUntilDone = true
      form.notifyDays = -1
      #expect(form.label(ofDays: form.notifyDays) == "1 day before")
      form.save()
      let id = try household.template(bathroom).id
      func dates() throws -> TemplateDates {
        let record = try household.store.read { try RecordColumns.fetch(.template, id: id, in: $0) }
        return try #require(record).templateDates
      }
      let nine = 9 * 60
      #expect(
        try dates()
          == TemplateDates(
            start: Offset(days: 0, minute: nine),
            due: Offset(days: 1, minute: nine),
            notifyAt: Offset(days: -1, minute: nine)
          )
      )

      // With no start, it is due that day, and the time to notify keeps its distance from the due date.
      form = try self.form(of: household.template(bathroom), in: model)
      #expect(!form.hasChanges)
      form.hasStartDate = false
      #expect(form.dueDays == 0 && form.notifyDays == -2)
      // It always has one of the two.
      form.hasDueDate = false
      #expect(form.hasStartDate && !form.hasDueDate)
      form.hasStartDate = false
      #expect(form.hasDueDate && !form.hasStartDate)
      form.save()
      #expect(try dates().start == nil && dates().due == Offset(days: 0))
      try household.setCompleted(household.task(kitchen).id, true)
      let made = try household.list(.owner).open.filter { $0.start == nil }
      #expect(try made.map(\.due) == [day("2026-12-28")])
    }
  }

  // Neither an item that is saved nor a new one, in a template or in a task of a project's.
  @Test func nothingInATemplateIsCheckedOff() throws {
    try withHousehold { household, _ in
      try household.add(bathroom)
      try household.edit(bathroom) { $0.checklist = [.init(text: "Sink")] }
      var project = TaskDraft(list: .owner)
      (project.title, project.isProject) = ("Garden", true)
      try household.add(project)
      try household.add(kitchen)
      try household.add("Mop")
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      try schedule("Garden", after: household.task("Mop"), in: model)
      #expect(try form(of: household.task(bathroom), in: model).canCheck)

      let form = try form(of: household.template(bathroom), in: model)
      form.setText(inRow: try #require(form.addItem()), to: "Tub")
      #expect(!form.canCheck)
      for item in form.checklist {
        form.setChecked(item, true)
        #expect(!form.isChecked(item) && form.failure == nil)
      }
      form.save()
      let items = try household.template(bathroom).checklist
      #expect(items.map(\.text) == ["Sink", "Tub"] && !items.contains(where: { $0.isChecked }))

      model.timeChanged()
      model.open(try household.template("Garden"))
      model.add()
      #expect(model.form?.canCheck == false)
    }
  }

  @Test func opensWhatIsLinkedInItsPlace() throws {
    try withHousehold { household, _ in
      try household.receiveSams(bathroom)
      try household.add(kitchen)
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      let form = try form(of: household.task(bathroom), in: model)
      #expect(form.comesAgain?.wait.label == "3 days after \(kitchen)")
      form.open(try #require(form.comesAgain).template)
      let template = try #require(model.form)
      #expect(template.isTemplate && model.person == .second)
      // A template goes on either list, but into no project.
      #expect(template.lists.allSatisfy({ $0.projects.isEmpty }))

      // One with changes asks first.
      template.draft.title = "Bath"
      let source = try #require(template.schedulers.first)
      template.open(source.id)
      #expect(model.form === template)
      template.leave(try #require(template.leaving))
      #expect(try model.form?.task?.id == household.task(kitchen).id && model.person == .owner)
      #expect(try household.template(bathroom).title == bathroom)
    }
  }

  // A project's opens as a project does, and takes new tasks of its own.
  @Test func opensAProjectsTemplate() throws {
    try withHousehold { household, _ in
      var project = TaskDraft(list: .owner)
      (project.title, project.isProject) = ("Garden", true)
      try household.add(project)
      try household.add(kitchen)
      let model = opened(household)
      try schedule("Garden", after: household.task(kitchen), in: model)
      let template = try household.template("Garden")
      model.timeChanged()
      model.open(template)
      #expect(model.path == [template.id] && model.project?.isTemplate == true)
      model.add()
      let form = try #require(model.form)
      #expect(form.placeLabel == "Garden" && !form.canChooseList && form.isInProject)
      form.draft.title = "Weed"
      form.save()
      model.timeChanged()
      #expect(model.project?.tasks.map(\.title) == ["Weed"])
      #expect(try household.task("Garden").tasks.isEmpty)
      let weed = try #require(model.project?.tasks.first)
      model.open(weed)
      #expect(model.form?.title == "Edit Task" && model.form?.canDelete == true)
      #expect(model.form?.deletion?.button == "Delete Task")
      model.form?.delete()
      model.timeChanged()
      #expect(model.project?.tasks.isEmpty == true)

      // Once nothing leads to it, its screen closes.
      try household.delete(household.task(kitchen).id)
      model.timeChanged()
      #expect(model.path.isEmpty)
    }
  }

  // One added to the other person's project can tell when it is done, in each entry when it goes into the template.
  @Test(arguments: Person.allCases)
  func aTaskForAProjectsTemplateTellsWhenItIsDone(list: Person) throws {
    try withHousehold { household, _ in
      let isTheirs = list == .second
      var project = TaskDraft(list: list)
      (project.title, project.isProject) = ("Garden", true)
      try household.add(project)
      try household.add(kitchen)
      let model = opened(household)
      try schedule("Garden", after: household.task(kitchen), in: model)
      for garden in [try household.task("Garden"), try household.template("Garden")] {
        model.timeChanged()
        model.open(garden)
        model.add()
        let form = try #require(model.form)
        #expect(form.assigns == isTheirs, "Template: \(garden.isTemplate)")
        #expect(form.canNotifyNow == (isTheirs && !garden.isTemplate))
        form.draft.title = garden.isTemplate ? "Weed" : "Prune"
        form.draft.notifyWhenDone = form.assigns
        form.save()
      }
      try household.setCompleted(household.task(kitchen).id, true)
      let entry = try #require(try household.list(list).upcoming.first)
      #expect(entry.tasks.map(\.title) == ["Weed"])
      let weed = try #require(entry.tasks.first)
      #expect(weed.assignedBy == (isTheirs ? .owner : nil))
      #expect(try household.record("Weed").id == weed.id)
      #expect(try household.record("Weed").bool(.notifyWhenDone) == isTheirs)
    }
  }

  // The next day, a template waits a day longer.
  @Test func theListChangesAtMidnightWhileATemplateWaits() throws {
    try withHousehold { household, time in
      try household.add("Trip", start: day("2026-12-29"))
      try household.add(bathroom)
      try household.add(kitchen)
      let model = opened(household)
      try schedule(bathroom, after: household.task(kitchen), in: model)
      model.timeChanged()
      @MainActor func first() -> UpcomingRow.ID? { model.list?.upcomingRows.first?.id }
      #expect(first() != .task(try household.task("Trip").id))
      time.advance(by: 36 * hour)
      model.timeChanged()
      #expect(first() == .task(try household.task("Trip").id))
    }
  }
}

// A chain is private, or visible to both people, as a whole.
@MainActor
struct ChainPrivacyTests {
  private func form(
    of task: TaskItem,
    in household: Household
  ) throws -> TaskFormModel {
    let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
    model.start()
    model.edit(task)
    return try #require(model.form)
  }

  private func records(_ household: Household) throws -> [SyncRecord] {
    try household.store.read { db in
      try RecordColumns.fetchAll(.task, in: db) + RecordColumns.fetchAll(.template, in: db)
    }
  }

  // Two chores that take turns, of which the kitchen was done once.
  private func addCircle(to household: Household) throws {
    try household.add(bathroom)
    try household.add(kitchen)
    try household.schedule(bathroom, after: kitchen)
    try household.pick(household.record(kitchen).templateID, for: household.template(bathroom))
    try household.setCompleted(household.task(kitchen).id, true)
  }

  // The same with a project in place of the bathroom.
  private func addProjectCircle(to household: Household, kitchenTask: String? = nil) throws {
    var draft = TaskDraft(list: .owner)
    (draft.title, draft.isProject) = ("Garden", true)
    try household.add(draft)
    draft = TaskDraft(list: .owner)
    (draft.title, draft.project) = ("Weed", try household.task("Garden").id)
    try household.add(draft)
    draft = TaskDraft(list: .owner)
    (draft.title, draft.isProject) = (kitchen, kitchenTask != nil)
    try household.add(draft)
    if let kitchenTask {
      draft = TaskDraft(list: .owner)
      (draft.title, draft.project) = (kitchenTask, try household.task(kitchen).id)
      try household.add(draft)
    }
    try household.schedule("Garden", after: kitchen)
    try household.pick(household.record(kitchen).templateID, for: household.template("Garden"))
    try household.setCompleted(household.task(kitchen).id, true)
  }

  @Test func hidingOneHidesAllThatPicksLinkItTo() throws {
    try withHousehold { household, _ in
      try addCircle(to: household)
      try household.add("Taxes")
      // The first bathroom picks nothing, and so isn't linked to the rest.
      let first = try #require(try household.list(.owner).open.first { $0.title == bathroom }).id
      let entry = try #require(try household.list(.owner).upcoming.first)
      var form = try form(of: entry, in: household)
      #expect(form.canBePrivate && form.linkedPrivacy == nil)
      form.draft.isPrivate = true
      #expect(form.linkedPrivacy == "\(kitchen) is hidden too.")
      form.save()
      let visible = try records(household).filter { !$0.isPrivate }
      #expect(Set(visible.map(\.id)) == [first, try household.task("Taxes").id])
      // No visible record names a private template, so it is a task of its own from now on.
      let cut = try #require(visible.first { $0.id == first })
      let templates = try records(household).filter(\.isTemplate).map(\.id)
      #expect(cut.fields[.template]?.value == .null && !templates.contains(cut.templateID))
      #expect(try household.list(.owner).open.first { $0.id == first }?.comesAgain == nil)
      #expect(try household.waiting().count == 3)

      form = try self.form(of: household.template(kitchen), in: household)
      form.draft.isPrivate = false
      #expect(form.linkedPrivacy == "Sam will see \(bathroom) too.")
      form.save()
      #expect(try records(household).allSatisfy { !$0.isPrivate })
    }
  }

  // One on the other person's list, or that they assigned, can't be hidden, so neither can the rest.
  @Test func nothingIsHiddenWhileOneCannotBe() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Mow")
      try household.receiveAssigned("Gutters")
      try household.add(kitchen)
      try household.schedule("Mow", after: kitchen)
      var form = try form(of: household.task(kitchen), in: household)
      #expect(!form.canBePrivate && form.isKeptVisible)
      #expect(form.linkedPrivacy == "This can't be private, since Mow is on Sam's list.")
      try household.schedule("Gutters", after: kitchen)
      form = try self.form(of: household.task(kitchen), in: household)
      #expect(form.linkedPrivacy == "This can't be private, since Sam assigned Gutters to you.")
      try household.pick(nil, for: household.task(kitchen))
      form = try self.form(of: household.task(kitchen), in: household)
      #expect(form.canBePrivate && form.linkedPrivacy == nil)
    }
  }

  // Nor while a project among them has a task that the other person assigned, from its template or a later entry.
  @Test func nothingIsHiddenWhileAProjectHasAnAssignedTask() throws {
    try withHousehold { household, _ in
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Garden", true)
      try household.add(draft)
      try household.receiveAssigned("Weed", [.project: .id(household.task("Garden").id)])
      try household.add(kitchen)
      try household.schedule("Garden", after: kitchen)
      try household.pick(household.record(kitchen).templateID, for: household.template("Garden"))
      try household.delete(household.task("Garden").id)
      let why = "This can't be private, since Sam assigned Weed to you."
      var form = try form(of: household.task(kitchen), in: household)
      #expect(!form.canBePrivate && form.isKeptVisible && form.linkedPrivacy == why)
      #expect(try !self.form(of: household.template("Garden"), in: household).canBePrivate)

      try household.setCompleted(household.task(kitchen).id, true)
      let entry = try #require(try household.list(.owner).upcoming.first)
      #expect(entry.title == "Garden")
      #expect(try !self.form(of: entry, in: household).canBePrivate)
      form = try self.form(of: household.template(kitchen), in: household)
      #expect(!form.canBePrivate && form.linkedPrivacy == why)
    }
  }

  // Assigned to the other person, the task shows, and so does what it schedules.
  @Test func assigningOneShowsTheRest() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, isPrivate: true)
      try household.add(kitchen, isPrivate: true)
      try household.schedule(bathroom, after: kitchen)
      #expect(try household.template(bathroom).isPrivate)
      let form = try form(of: household.task(kitchen), in: household)
      form.place = .list(.second)
      #expect(form.linkedPrivacy == "Sam will see \(bathroom) too.")
      form.save()
      #expect(try !household.template(bathroom).isPrivate)
      // The bathroom to do is no part of the chain. A private one may name a visible template.
      #expect(try household.list(.owner).open.first?.isPrivate == true)
    }
  }

  // One that was picked before the switch was turned stays picked, and has to be changed first.
  @Test func aPrivateTaskAndAVisibleOneNeverScheduleEachOther() throws {
    try withHousehold { household, _ in
      try household.add(bathroom)
      let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
      model.start()
      model.add()
      let form = try #require(model.form)
      form.draft.title = kitchen
      form.repeats = .afterDone
      form.pick(try #require(form.pickSections(matching: "").first?.choices.first).id)
      #expect(form.canSave)
      form.draft.isPrivate = true
      #expect(!form.canSave)
      #expect(
        form.scheduleWarning == "\(bathroom) isn't private, so a private task can't schedule it."
      )
      form.pick(nil)
      #expect(form.canSave && form.scheduleWarning == nil)

      // It isn't hidden along with a task that is on the list already, either.
      try household.add(kitchen)
      let other = try self.form(of: household.task(kitchen), in: household)
      other.repeats = .afterDone
      other.pick(try household.record(bathroom).templateID)
      other.draft.isPrivate = true
      #expect(!other.canSave && other.scheduleWarning != nil && other.linkedPrivacy == nil)
    }
  }

  // Without a pick, it is linked to nothing, but what it came from stays private.
  @Test func showingAnEntryAloneCutsIt() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, isPrivate: true)
      try household.add(kitchen, isPrivate: true)
      try household.schedule(bathroom, after: kitchen)
      try household.setCompleted(household.task(kitchen).id, true)
      try household.setCompleted(household.list(.owner).completed[0].id, false)
      try household.setCompleted(household.task(kitchen).id, true)
      try household.setCompleted(household.list(.owner).open[0].id, true)
      let entry = try #require(try household.list(.owner).upcoming.first)
      let form = try form(of: entry, in: household)
      form.draft.isPrivate = false
      #expect(form.linkedPrivacy == nil)
      form.save()
      let record = try #require(try records(household).first { $0.id == entry.id })
      #expect(!record.isPrivate && record.fields[.template]?.value == .null)
    }
  }

  // Another phone of Alex's hid the kitchen and the template, not having heard of the entry that this one
  // made of it, or of Sam's pick.
  @Test func settlesWhatTwoPhonesLeftApart() throws {
    try withHousehold { household, time in
      try addCircle(to: household)
      try household.receiveSams("Mow")
      try household.pick(household.record(kitchen).templateID, for: household.task("Mow"))
      let entry = try #require(try household.list(.owner).upcoming.first).id
      #expect(try household.store.read(household.unsettledChains) == nil)
      time.advance(by: hour)
      let done = try #require(try household.list(.owner).completed.first).id
      let hidden = try records(household).filter { $0.isTemplate || $0.id == done }
      let clock = SyncClock(time: milliseconds(time.now), counter: 0, phone: UUID())
      let mark = Person.owner.marking(true).mapValues { SyncField($0, clock: clock) }
      try household.store.receive(
        hidden.map { SyncRecord(type: $0.type, id: $0.id, fields: mark) }
      )
      let unsettled = try #require(try household.store.read(household.unsettledChains))
      let mow = try household.task("Mow").id
      #expect(unsettled.hidden == [entry] && unsettled.unpicked == [mow])
      #expect(unsettled.cut.count == 1)
      try household.settleChains()
      #expect(try household.store.read(household.unsettledChains) == nil)
      let visible = try records(household).filter { !$0.isPrivate }
      #expect(visible.count == 2 && visible.allSatisfy { $0.pick == nil })
      #expect(
        visible.allSatisfy { record in !hidden.contains { $0.id == record.templateID } }
      )
      // Each is only just later than what it replaced, so whatever anyone did since counts.
      #expect(visible.allSatisfy { $0.fields.values.allSatisfy { $0.clock < clock } })
    }
  }

  // Neither a project that someone skipped nor its tasks show, but both can come back, and each says by itself
  // who may see it. Alex hides the rest on this phone, or on another that hadn't heard of the project.
  @Test(arguments: [false, true])
  func hidesTheTasksOfAProjectThatIsGone(isElsewhere: Bool) throws {
    try withHousehold { household, time in
      try addProjectCircle(to: household)
      let entry = try #require(try household.list(.owner).upcoming.first)
      // Deleted before the project was, it can be put back by itself.
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.project) = ("Prune", entry.id)
      try household.add(draft)
      try household.delete(household.task("Prune").id)
      try household.skip(entry)
      time.advance(by: hour)
      if isElsewhere {
        let clock = SyncClock(time: milliseconds(time.now), counter: 0, phone: UUID())
        let mark = Person.owner.marking(true).mapValues { SyncField($0, clock: clock) }
        let hidden = try records(household)
          .filter { $0.isTemplate || $0.string(.title) == kitchen }
        try household.store.receive(
          hidden.map { SyncRecord(type: $0.type, id: $0.id, fields: mark) }
        )
        try household.settleChains()
        try household.settleProjects()
      } else {
        try household.edit(kitchen) { $0.isPrivate = true }
      }
      @MainActor func gone() throws -> [SyncRecord] {
        try records(household).filter { $0.id == entry.id || $0.projectID == entry.id }
      }
      #expect(try gone().count == 3 && gone().allSatisfy(\.isPrivate))
      #expect(try household.store.read(household.unsettledProjects).isEmpty)

      time.advance(by: hour)
      try household.edit(kitchen) { $0.isPrivate = false }
      #expect(try gone().allSatisfy { !$0.isPrivate })
      try household.restore(entry.id)
      let back = try #require(try household.list(.owner).upcoming.first { $0.id == entry.id })
      #expect(back.tasks.map(\.title) == ["Weed"])
    }
  }

  // What becomes of an entry whose chain is hidden while what made it has to stay visible.
  enum HiddenEntry: CaseIterable { case staysHidden, isShownAgain, wasDeleted, hadItsTaskDeleted }

  // Sam's task keeps a skipped project from being hidden with the kitchen, which it then no longer schedules. So
  // putting it back leaves the kitchen that skipping it made: hidden, shown again since, or put back since when it,
  // or a task of it, was deleted as the rest was hidden.
  @Test(arguments: HiddenEntry.allCases)
  func puttingBackLeavesWhatWasHiddenWithoutIt(made: HiddenEntry) throws {
    try withHousehold { household, time in
      try addProjectCircle(to: household, kitchenTask: made == .hadItsTaskDeleted ? "Mop" : nil)
      let entry = try #require(try household.list(.owner).upcoming.first)
      try household.receiveAssigned("Water", [.project: .id(entry.id)])
      try household.skip(entry)
      let next = try #require(try household.list(.owner).upcoming.first)
      let deleted: UUID? =
        switch made {
        case .staysHidden, .isShownAgain: nil
        case .wasDeleted: next.id
        case .hadItsTaskDeleted: try #require(next.tasks.first).id
        }
      time.advance(by: hour)
      if let deleted { try household.delete(deleted) }
      let form = try form(of: household.task(kitchen), in: household)
      form.draft.isPrivate = true
      form.save()
      time.advance(by: hour)
      if let deleted { try household.restore(deleted) }
      if made == .isShownAgain { try household.edit(kitchen) { $0.isPrivate = false } }
      time.advance(by: hour)
      try household.restore(entry.id)
      let upcoming = try household.list(.owner).upcoming
      let back = try #require(upcoming.first { $0.id == entry.id })
      #expect(!back.isPrivate && !back.hasNext)
      #expect(Set(back.tasks.map(\.title)) == ["Weed", "Water"])
      let rest = upcoming.filter { $0.id != entry.id }
      #expect(rest.map(\.id) == [next.id])
      #expect(rest.allSatisfy { $0.isPrivate == (made != .isShownAgain) && $0.hasNext })
    }
  }

  // Alex's other phone, which had heard of neither, added a task to a project that this one took back and then
  // hid. The project comes back, and hides that task in the same edit.
  @Test func aProjectThatComesBackHidesWhatWasAdded() throws {
    try withHousehold { household, time in
      try addProjectCircle(to: household)
      let entry = try #require(try household.list(.owner).upcoming.first)
      try household.setCompleted(household.list(.owner).completed[0].id, false)
      time.advance(by: hour)
      try household.edit(kitchen) { $0.isPrivate = true }
      let clock = SyncClock(time: milliseconds(time.now) - 60_000, counter: 0, phone: UUID())
      let added: [FieldName: FieldValue] = [
        .title: .string("Prune"), .list: .id(Person.owner.id), .project: .id(entry.id),
        .position: .string("9"),
      ]
      try household.store.receive([
        SyncRecord(type: .task, id: UUID(), fields: added.mapValues { SyncField($0, clock: clock) })
      ])
      try household.settleProjects()
      #expect(try household.store.read(household.unsettledProjects).isEmpty)
      let back = try #require(try household.list(.owner).upcoming.first { $0.id == entry.id })
      #expect(back.isPrivate && back.tasks.map(\.title) == ["Weed", "Prune"])
      let tasks = try records(household).filter { $0.projectID == entry.id }
      #expect(tasks.count == 2 && tasks.allSatisfy(\.isPrivate))
    }
  }

  // The rest may have yet to arrive.
  @Test func leavesOneThatWasShownLater() throws {
    try withHousehold { household, time in
      try household.add(bathroom, isPrivate: true)
      try household.add(kitchen, isPrivate: true)
      try household.schedule(bathroom, after: kitchen)
      time.advance(by: hour)
      let clock = SyncClock(time: milliseconds(time.now), counter: 0, phone: UUID())
      let mark = Person.owner.marking(false).mapValues { SyncField($0, clock: clock) }
      try household.store.receive([
        SyncRecord(type: .task, id: household.task(kitchen).id, fields: mark)
      ])
      #expect(try household.store.read(household.unsettledChains) == nil)
      // Until then, it schedules nothing.
      #expect(try !household.task(kitchen).hasNext && household.waiting().isEmpty)
    }
  }
}
