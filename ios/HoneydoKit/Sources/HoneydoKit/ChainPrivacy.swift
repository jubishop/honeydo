import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// Hiding and showing all that picks link as one, since a visible task that schedules a private one would tell
// the other person of it.
extension Chains {
  // Whether a person can hide one: only on their own list, and not when the other person assigned it, or a
  // task in it, to them. Out of a hidden project that is gone, that task would come back on their phone.
  func canHide(_ held: HeldTask, _ person: Person) -> Bool {
    held.list == person && held.assigned == nil
  }

  // What hiding or showing an entry or template takes along. A pick between a private one and a visible one
  // doesn't count, and so takes nothing.
  func linked(to id: UUID) -> [HeldTask] {
    guard let first = held(id) else { return [] }
    return Array(reached(from: [first]) { $1.record.isPrivate == $0.record.isPrivate }.dropFirst())
  }

  func held(_ id: UUID) -> HeldTask? { entries[id] ?? templates[id] }

  // These, and every entry and template that picks lead to from them in either direction, whatever has become
  // of each, while `isLinked` lets one lead to another.
  fileprivate func reached(
    from first: [HeldTask],
    while isLinked: (HeldTask, HeldTask) -> Bool
  ) -> [HeldTask] {
    var found = first
    var ids = Set(first.map(\.id))
    var index = 0
    while index < found.count {
      let held = found[index]
      index += 1
      for other in neighbors(of: held) where !ids.contains(other.id) && isLinked(held, other) {
        ids.insert(other.id)
        found.append(other)
      }
    }
    return found
  }

  // What it picks, and what picks it.
  private func neighbors(of held: HeldTask) -> [HeldTask] {
    let picked = held.record.pick.flatMap { templates[$0.template] }
    guard held.record.isTemplate else { return [picked].compactMap(\.self) }
    let pickers = (Array(entries.values) + Array(templates.values))
      .filter { $0.record.pick?.template == held.id }
    return [picked].compactMap(\.self) + pickers
  }

  // What has to change for a chain to be hidden as a whole that two phones' edits left partly visible, since
  // one made an entry, say, while the other hid the rest.
  struct Settling: Equatable {
    var hidden: [UUID] = []
    // Those whose pick goes instead, since one of the two can't be hidden.
    var unpicked: [UUID] = []
    // Those that stay visible, and so can't name their template.
    var cut: [UUID] = []

    var isEmpty: Bool { hidden.isEmpty && unpicked.isEmpty && cut.isEmpty }
  }

  // What this person's phone changes for that. One that was marked, or put on its list, later than the private
  // ones were hidden stays as it is, as while the phone has yet to hear that the rest were shown too.
  func settling(for person: Person) -> Settling {
    var settling = Settling()
    let hidden = (Array(entries.values) + Array(templates.values)).filter(\.record.isPrivate)
      .sorted { $0.id.uuidString < $1.id.uuidString }
    // Each private one, with when its chain was last hidden.
    var marks: [UUID: SyncClock] = [:]
    for held in hidden where marks[held.id] == nil {
      let chain = reached(from: [held]) { $1.record.isPrivate }
      let mark = chain.compactMap(\.record.whenMarked).max()
      for held in chain { marks[held.id] = mark }
      var visible: [HeldTask] = []
      _ = reached(from: chain) { from, other in
        guard !other.record.isPrivate, let mark, (other.record.whenMarked ?? mark) < mark else {
          return false
        }
        if canHide(other, person) {
          visible.append(other)
          return true
        }
        let picker = from.record.pick?.template == other.id ? from : other
        settling.unpicked.append(picker.id)
        return false
      }
      for held in visible { marks[held.id] = mark }
      settling.hidden += visible.map(\.id)
    }
    for entry in entries.values.sorted(by: { $0.id.uuidString < $1.id.uuidString })
    where marks[entry.id] == nil {
      guard let mark = marks[entry.record.templateID], let marked = entry.record.whenMarked,
        marked < mark
      else { continue }
      settling.cut.append(entry.id)
    }
    return settling
  }

  // The entries that stay visible, or become it, while their template is private or becomes it.
  fileprivate func cut(by isPrivate: Bool, _ changed: Set<UUID>) -> [HeldTask] {
    func willBePrivate(_ held: HeldTask) -> Bool {
      changed.contains(held.id) ? isPrivate : held.record.isPrivate
    }
    return entries.values.filter { entry in
      guard let template = templates[entry.record.templateID],
        changed.contains(entry.id) || changed.contains(template.id)
      else { return false }
      return !willBePrivate(entry) && willBePrivate(template)
    }
  }
}

extension HeldTask {
  // What of it someone assigned to the person whose list it is on: itself, or the first such task that it has, or
  // has again once it is back.
  var assigned: SyncRecord? { ([record] + tasks + goneTasks).first { $0.assigner != nil } }
}

extension SyncRecord {
  // When anyone last said who may see it.
  fileprivate var whenMarked: SyncClock? {
    [.markedPrivate, .hiddenByOwner, .hiddenBySecond, .list, .assignedBy]
      .compactMap { fields[$0]?.clock }.max()
  }
}

extension Household {
  // Hides or shows all that goes along as the edit makes `after` of an entry or template, which it has yet to
  // write. `chains` are those from before, but for what the edit picks.
  func takeAlong(with after: SyncRecord, in chains: Chains, in edit: inout RecordEdit) {
    guard let before = chains.held(after.id), before.record.isPrivate != after.isPrivate,
      let person = Person(id: edit.member)
    else { return }
    let isPrivate = after.isPrivate
    let linked = after.projectID == nil ? chains.linked(to: after.id) : []
    let (changed, others) = (
      linked.filter { !isPrivate || chains.canHide($0, person) },
      linked.filter { isPrivate && !chains.canHide($0, person) }
    )
    // No visible record ever names a private template.
    for entry in chains.cut(by: isPrivate, Set(changed.map(\.id) + [after.id])) {
      edit.write(entry.record, [.template: .null])
    }
    for held in others where held.record.pick != nil { unpick(held, in: chains, in: &edit) }
    for held in changed {
      guard let list = held.list else { continue }
      edit.write(held.record, held.record.mark(isPrivate, by: list))
      copy(of: held, movedTo: nil, isPrivate: isPrivate, in: &edit)
    }
  }

  // Takes the pick from one that can't be hidden with the rest. The write is only just later than the pick, since
  // an entry that was taken back comes back once someone changes it. As this one makes no other from now on, the
  // entry that it made stays when someone puts this one back, even on a phone that hasn't heard of this. For
  // that, it counts as changed, by a write that says nothing new and loses to whatever people do to it.
  private func unpick(_ held: HeldTask, in chains: Chains, in edit: inout RecordEdit) {
    let clock = edit.justAfter(held.record, writing: [.repeats])
    edit.write(held.record, [.repeats: .null], clock: clock)
    // Someone can yet put it back, or a task of it, if they deleted that.
    guard let next = chains.entries[held.record.nextEntryID]?.record, !next.isTakenBack,
      next.isAsMade
    else { return }
    let afterMaking = SyncClock(time: 1, counter: 0, phone: edit.phone)
    edit.write(next, [.timesPutBack: .integer(0)], clock: afterMaking)
  }

  // What two phones' edits left partly visible, or nil when nothing did.
  func unsettledChains(in db: Database) throws -> Chains.Settling? {
    guard let person = try Self.person(db),
      try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM template)") == true
    else { return nil }
    let settling = try chains(in: db).settling(for: person)
    return settling.isEmpty ? nil : settling
  }

  // Settles that. No person asked for it, so each write is only just later than what it replaces, and loses to
  // any that someone made since and this phone hasn't heard of.
  func settleChains() throws {
    try store.edit(byPerson: false) { edit in
      guard let settling = try unsettledChains(in: edit.db) else { return }
      let chains = try chains(in: edit.db)
      func write(_ record: SyncRecord, _ values: [FieldName: FieldValue]) {
        edit.write(record, values, clock: edit.justAfter(record, writing: values.keys))
      }
      for entry in settling.cut.compactMap(chains.held) { write(entry.record, [.template: .null]) }
      for held in settling.unpicked.compactMap(chains.held) { unpick(held, in: chains, in: &edit) }
      for held in settling.hidden.compactMap(chains.held) {
        guard let list = held.list else { continue }
        // Its tasks follow, once the phone sees that they differ.
        write(held.record, held.record.mark(true, by: list))
      }
    }
  }
}
