import AppSync
import Foundation
import HoneydoSync
import Testing

// What Honeydo gives the bundle to sync, whose names never change once phones and a server that
// have shipped rely on them.
struct DefinitionTests {
  @Test func namesTheHeaders() {
    #expect(honeydo.headers.appKey == "Honeydo-App-Key")
    #expect(honeydo.headers.client == "Honeydo-Client")
    #expect(honeydo.headers.member == "Honeydo-Member")
    #expect(honeydo.headers.requestID == "Honeydo-Request-Id")
  }

  // Each person reads a feed of their own, and nobody else reads any.
  @Test func givesEachPersonAFeed() {
    #expect(honeydo.members == Person.allCases.map(\.id))
    #expect(honeydo.feeds.names == ["owner", "second"])
    #expect(honeydo.feeds.name(for: Person.owner.id) == "owner")
    #expect(honeydo.feeds.name(for: Person.second.id) == "second")
    #expect(honeydo.feeds.name(for: UUID()) == nil)
  }

  @Test func readsAFieldNeverWrittenAsEmpty() {
    let expected: [String: FieldValue] = [
      "title": .string(""), "note": .string(""), "list": .null, "assignedBy": .null,
      "private": .bool(false), "hiddenByOwner": .bool(false), "hiddenBySecond": .bool(false),
      "position": .string(""), "start": .null, "due": .null,
      "repeats": .null, "movedFrom": .null, "usual": .null, "history": .object([:]),
      "itemHistory": .object([:]), "checklist": .items([:]), "isProject": .bool(false),
      "project": .null, "turnChecks": .object([:]), "deletedTasks": .ids([]), "photo": .null,
      "completedAt": .null, "completedBy": .null, "notifyWhenStarts": .bool(false),
      "notifyWhenDue": .bool(false), "notifyAt": .null, "remindEvery": .null,
      "notifyNow": .bool(false), "notifyWhenDone": .bool(false), "snoozedUntil": .null,
      "deleted": .bool(false), "deletedBy": .null, "template": .null, "timesPutBack": .null,
      "scheduled": .null, "skipped": .bool(false), "takenBack": .bool(false),
      "someday": .bool(false),
    ]
    #expect(honeydo.types.map(\.rawValue) == ["task", "template"])
    #expect(honeydo.typesInFeeds == [.task, .template])
    #expect(Set(RecordType.task.fieldNames.map(\.rawValue)) == Set(expected.keys))
    let task = SyncRecord(type: .task, id: UUID())
    for (field, value) in expected {
      #expect(task.value(FieldName(rawValue: field)) == value, "\(field)")
    }
  }

  // Anyone may change any field at any time.
  @Test func hasNoImmutableField() {
    for type in honeydo.types {
      for field in type.fieldNames {
        #expect(type.rule(field)?.isImmutable == false, "\(type.rawValue) \(field.rawValue)")
      }
    }
  }
}
