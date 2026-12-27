import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Testing
import UserNotifications

@testable import HoneydoKit

// Whether the server may notify the person, where its pushes go, and what the app does with those it
// gets, against stand-ins for iOS and the server.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationsModelTests {
  private static let alex = Viewer(person: .owner, names: testNames)

  // The app's token as Apple gives it, and as the server gets it.
  private static let token = Data([0x0A] + Array(repeating: 0xBC, count: 31))
  private static let hexadecimal = "0a" + String(repeating: "bc", count: 31)

  private func registration(
    _ token: String = hexadecimal,
    zone: String = "America/Los_Angeles"
  ) -> DeviceRegistration {
    DeviceRegistration(
      token: token,
      environment: .sandbox,
      topic: "com.example.Honeydo",
      timeZone: zone
    )
  }

  private func install(_ app: TestApp) throws -> UUID? {
    try app.household.store.read { db in try SyncState.fetch(db)?.phoneID }
  }

  private func notification(_ category: PushCategory, _ task: UUID) -> DeliveredNotification {
    DeliveredNotification(
      id: UUID().uuidString,
      content: NotificationContent(category: category, task: task)
    )
  }

  @Test func itAsksOnceSomeoneHasChosenWhoUsesThePhone() async throws {
    try await withApp { app in
      app.model.setActive(true)
      await until { app.model.phase == .choosing(testNames) }
      await app.model.notifications.opening?.value
      #expect(app.notifications.asked == 0)
      #expect(app.model.notifications.permission == .undecided)

      app.model.choose(testNames.choices[1])
      await until { app.model.notifications.permission == .allowed }
      #expect(app.notifications.asked == 1)
      app.model.notifications.received(token: Self.token)
      let install = try install(app)
      #expect(
        await app.server.registrations(1) == [
          .init(
            method: "PUT",
            install: install,
            person: Person.second.id,
            registration: registration()
          )
        ]
      )
      #expect(app.reporter.reported.isEmpty)
    }
  }

  // iOS's question makes the app inactive for as long as it shows.
  @Test func openingTheAppAgainAsksNothing() async throws {
    try await withApp(of: .owner) { app in
      app.model.setActive(true)
      app.model.setActive(false)
      app.model.setActive(true)
      await until { app.model.notifications.permission == .allowed }
      app.model.setActive(false)
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      #expect(app.notifications.asked == 1)
      #expect(app.notifications.tokenRequests == 2)
    }
  }

  @Test func theServerHearsOfThePhoneEachTimeItOpensAndWheneverThatChanges() async throws {
    try await withApp(of: .owner) { app in
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      app.model.notifications.received(token: Self.token)
      _ = await app.server.registrations(1)
      // The same token says nothing new until the app next opens.
      app.model.notifications.received(token: Self.token)
      app.model.notifications.timeChanged()
      let other = Data(repeating: 0xAB, count: 32)
      app.model.notifications.received(token: other)
      _ = await app.server.registrations(2)
      app.model.setActive(false)
      app.model.notifications.received(token: Self.token)
      app.model.setActive(true)
      let sent = await app.server.registrations(3).map(\.registration?.token)
      let second = String(repeating: "ab", count: 32)
      #expect(sent == [Self.hexadecimal, second, Self.hexadecimal])
    }
  }

  @Test func itTriesUntilTheServerHasThePhone() async throws {
    try await withApp(of: .owner, FakeHouseholdServer(sync: .offline)) { app in
      app.model.setActive(true)
      await app.model.asking?.value
      await app.model.notifications.opening?.value
      app.model.notifications.received(token: Self.token)
      #expect(await app.namesSleeper.sleeping() == .seconds(30))
      app.server.set(sync: .accepting)
      app.server.set(deviceStatus: 503)
      app.namesSleeper.wake()
      _ = await app.server.registrations(1)
      #expect(await app.namesSleeper.sleeping() == .seconds(30))
      app.server.set(deviceStatus: 204)
      app.namesSleeper.wake()
      _ = await app.server.registrations(2)
      #expect(app.reporter.reported.isEmpty)
    }
  }

  // It would be refused again, so it waits until the app next opens.
  @Test func aRefusalIsReported() async throws {
    try await withApp(of: .owner) { app in
      app.server.set(deviceStatus: 400)
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      app.model.notifications.received(token: Self.token)
      _ = await app.server.registrations(1)
      app.model.setActive(false)
      app.server.set(deviceStatus: 204)
      app.model.setActive(true)
      #expect(await app.server.registrations(2).count == 2)
      #expect(app.reporter.reported == [.refused(status: 400, code: nil)])
    }
  }

  // Only the report says why Apple refused a token, or what else went wrong, so it names each error
  // apart from others of its type, without the text that iOS gives it.
  @Test func eachSystemErrorIsReportedOnceByItsDomainAndCode() async throws {
    try await withApp { app in
      let text = [NSLocalizedDescriptionKey: "Fix the gate"]
      for code in [3000, 3010, 3000] {
        app.model.notifications.tokenFailed(
          NSError(domain: NSCocoaErrorDomain, code: code, userInfo: text)
        )
      }
      app.model.notifications.tokenFailed(DatabaseError(resultCode: .SQLITE_FULL))
      app.model.notifications.tokenFailed(URLError(.timedOut))
      #expect(
        app.reporter.reported == [
          .failure("NSCocoaErrorDomain 3000"), .failure("NSCocoaErrorDomain 3010"),
          .failure("GRDB.DatabaseError 13"),
        ]
      )
    }
  }

  @Test func withNotificationsOffTheServerSendsNoneAndSettingsSaysSo() async throws {
    let denied = FakeNotificationSystem(.denied)
    try await withApp(of: .owner, notifications: denied) { app in
      app.model.setActive(true)
      let install = try install(app)
      #expect(
        await app.server.registrations(1) == [
          .init(
            method: "DELETE",
            install: install,
            person: Person.owner.id,
            registration: nil
          )
        ]
      )
      #expect(app.notifications.asked == 0)
      app.model.openSettings(for: Self.alex)
      let settings = try #require(app.model.settings)
      #expect(settings.hasNotificationsOff)

      // Turned back on in iOS's Settings, which the app was left for.
      app.model.setActive(false)
      denied.answer = .allowed
      app.model.setActive(true)
      await until { !settings.hasNotificationsOff }
      app.model.notifications.received(token: Self.token)
      #expect(await app.server.registrations(2).last?.method == "PUT")
    }
  }

  @Test func aPhoneThatChangesHandsStopsGettingTheFirstPersonsNotifications() async throws {
    let allowed = FakeNotificationSystem(.allowed)
    try await withApp(of: .owner, notifications: allowed) { app in
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      app.model.notifications.received(token: Self.token)
      _ = await app.server.registrations(1)
      allowed.shown = [notification(.reminder, UUID()), notification(.done, UUID())]

      app.model.openSettings(for: Self.alex)
      let settings = try #require(app.model.settings)
      settings.selection = .second
      await settings.change?.value
      await app.model.notifications.tidying?.value
      #expect(settings.failure == nil)
      #expect(allowed.shown.isEmpty)
      let sent = await app.server.registrations(3)
      #expect(sent.map(\.method) == ["PUT", "DELETE", "PUT"])
      #expect(sent.map(\.person) == [Person.owner.id, Person.owner.id, Person.second.id])
    }
  }

  // An edit made once the server has dropped the phone stops the change, and the server gets the
  // phone back. By then the notifications are cleared, so none of the first person's stay on a phone
  // that does change hands.
  @Test func anEditStopsAChangeOfHands() async throws {
    let allowed = FakeNotificationSystem(.allowed)
    try await withApp(of: .owner, notifications: allowed) { app in
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      app.model.notifications.received(token: Self.token)
      _ = await app.server.registrations(1)
      allowed.shown = [notification(.reminder, UUID())]
      allowed.cleared = {
        #expect(app.server.devices.map(\.method) == ["PUT", "DELETE"])
        #expect(throws: Never.self) { try app.household.add("Dishes") }
      }
      app.model.openSettings(for: Self.alex)
      let settings = try #require(app.model.settings)
      settings.selection = .second
      await settings.change?.value
      #expect(settings.selection == .owner)
      #expect(settings.failure?.hasPrefix("This phone is still Alex's") == true)
      #expect(allowed.shown.isEmpty)
      let sent = await app.server.registrations(3)
      #expect(sent.map(\.method) == ["PUT", "DELETE", "PUT"])
      #expect(Set(sent.map(\.person)) == [Person.owner.id])
    }
  }

  // The phone stays its person's when the server can't be told, and so do its notifications.
  @Test func aChangeThatTheServerDoesNotHearOfDoesNotHappen() async throws {
    let allowed = FakeNotificationSystem(.allowed)
    try await withApp(of: .owner, notifications: allowed) { app in
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      app.model.notifications.received(token: Self.token)
      _ = await app.server.registrations(1)
      let kept = notification(.reminder, UUID())
      allowed.shown = [kept]
      app.server.set(deviceStatus: 503)
      app.model.openSettings(for: Self.alex)
      let settings = try #require(app.model.settings)
      settings.selection = .second
      await settings.change?.value
      #expect(settings.selection == .owner)
      #expect(settings.failure?.hasPrefix("This phone is still Alex's") == true)
      #expect(allowed.shown == [kept])
      let sent = await app.server.registrations(3)
      #expect(sent.map(\.method) == ["PUT", "DELETE", "PUT"])
      #expect(Set(sent.map(\.person)) == [Person.owner.id])
    }
  }

  // Without the app on screen, as when iOS launches it for the button.
  @Test func aButtonsEditSyncsInTheBackground() async throws {
    try await withApp(of: .owner, notifications: FakeNotificationSystem(.allowed)) { app in
      try app.household.receiveAssigned("Pick up the cake", [.due: .string("2026-12-25")])
      let task = try app.household.task("Pick up the cake").id
      await app.model.notifications.tidying?.value
      #expect(app.notifications.badge == 1)
      await app.model.notifications.perform(.done, on: task)
      #expect(try app.household.completed(.owner) == ["Pick up the cake"])
      #expect(try app.household.store.read(Outbox.summary).pendingEdits == 0)
      #expect(app.notifications.badge == 0)
      #expect(!app.notifications.hasSendingRequest)
    }
  }

  // Once iOS gives the app time with a network, it goes. The app asks for that before its own time is
  // up, since iOS can suspend it then.
  @Test func aButtonPressedOfflineAsksForTimeToSend() async throws {
    let offline = FakeHouseholdServer(sync: .offline)
    try await withApp(of: .owner, offline) { app in
      try app.household.receiveAssigned("Pick up the cake")
      let task = try app.household.task("Pick up the cake").id
      let pressed = Task { await app.model.notifications.perform(.inAnHour, on: task) }
      // iOS's time runs out during the wait after the first failure.
      _ = await app.syncSleeper.sleeping()
      #expect(app.notifications.hasSendingRequest)
      pressed.cancel()
      await pressed.value
      #expect(app.notifications.hasSendingRequest)
      #expect(try app.household.store.read(Outbox.summary).pendingEdits > 0)

      app.server.set(sync: .accepting)
      #expect(await app.model.notifications.sendWaiting(inBackgroundTask: true))
      #expect(try app.household.store.read(Outbox.summary).pendingEdits == 0)
      #expect(!app.notifications.hasSendingRequest)
    }
  }

  // More time wouldn't help until the person updates the app.
  @Test func aButtonPressedInAnOldBuildAsksForNoTime() async throws {
    let old = FakeHouseholdServer(sync: .updateRequired)
    try await withApp(of: .owner, old) { app in
      try app.household.receiveAssigned("Pick up the cake")
      let task = try app.household.task("Pick up the cake").id
      await app.model.notifications.perform(.done, on: task)
      #expect(try app.household.store.read(Outbox.summary).pendingEdits > 0)
      #expect(!app.notifications.hasSendingRequest)
    }
  }

  @Test func eachButtonWritesItsOwnField() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Pick up the cake")
      let task = try household.task("Pick up the cake").id
      try household.perform(.inAnHour, on: task)
      let snoozed = try household.record("Pick up the cake")
      #expect(snoozed.latestFields == [.snoozedUntil])
      #expect(snoozed.integer(.snoozedUntil) == milliseconds(noon + hour))
      try household.perform(.tomorrow, on: task)
      let tomorrow = try household.record("Pick up the cake").integer(.snoozedUntil)
      #expect(tomorrow == milliseconds(noon + 20 * hour))
      try household.perform(.done, on: task)
      let done = try household.record("Pick up the cake")
      #expect(done.latestFields == [.completedAt, .completedBy])
      #expect(done.integer(.completedAt) == milliseconds(noon))
    }
  }

  // Clocks go forward in the night of March 13, 2027, when 8:00 AM is 19 hours after noon.
  @Test func tomorrowMorningIsByTheClock() throws {
    try withHousehold { household, time in
      time.advance(by: 78 * 24 * hour)
      try household.add("Call the plumber")
      let task = try household.task("Call the plumber").id
      try household.perform(.tomorrow, on: task)
      #expect(
        try household.record("Call the plumber").integer(.snoozedUntil)
          == milliseconds(time.now + 19 * hour)
      )
    }
  }

  // Its notification came before its first sync, so what the button says goes to the server alone.
  @Test func aButtonWorksForATaskThePhoneHasYetToGet() throws {
    try withHousehold { household, _ in
      let task = UUID()
      try household.perform(.inAnHour, on: task)
      try household.perform(.done, on: task)
      let record = try #require(
        try household.store.read { db in try RecordColumns.fetch(.task, id: task, in: db) }
      )
      #expect(Set(record.fields.keys) == [.snoozedUntil, .completedAt, .completedBy])
      #expect(try household.open(.owner).isEmpty && household.completed(.owner).isEmpty)
    }
  }

  @Test func aButtonOnATaskThatIsDoneOrGoneChangesNothing() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Done", [.completedAt: .integer(1)])
      try household.receiveAssigned("Deleted", [.deleted: .bool(true)])
      try household.receiveSams("Assigned back")
      let ids = try household.store.read { db in
        try RecordColumns.fetchAll(.task, in: db).map(\.id)
      }
      #expect(ids.count == 3)
      for id in ids {
        for action in NotificationAction.allCases { try household.perform(action, on: id) }
      }
      #expect(try household.store.read(Outbox.summary).pendingEdits == 0)
    }
  }

  // Private ones too, and those of the other list aren't the person's.
  @Test func theBadgeCountsWhatIsDueTodayOrOverdue() async throws {
    try await withApp(of: .owner, notifications: FakeNotificationSystem(.allowed)) { app in
      try app.household.add("Yesterday", due: day("2026-12-24"))
      try app.household.add("Today", due: day("2026-12-25"), isPrivate: true)
      try app.household.add("Tonight", due: Due(at: noon + 11 * hour))
      try app.household.add("Midnight", due: Due(at: noon + 12 * hour))
      try app.household.add("Tomorrow", due: day("2026-12-26"))
      try app.household.add("Someday")
      try app.household.add("Sam's", to: .second, due: day("2026-12-25"))
      // Edits on two phones can come to a start after the due date, by which alone it counts.
      try app.household.receiveAssigned(
        "Not started",
        [.start: .string("2026-12-28"), .due: .string("2026-12-25")]
      )
      @MainActor func badge() async -> Int? {
        await app.model.notifications.tidying?.value
        return app.notifications.badge
      }
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      #expect(await badge() == 4)

      try app.household.setCompleted(app.household.task("Today").id, true)
      app.model.notifications.timeChanged()
      #expect(await badge() == 3)

      app.time.advance(by: 12 * hour)
      app.model.notifications.timeChanged()
      #expect(await badge() == 5)
    }
  }

  @Test func whatATaskNoLongerCallsForIsCleared() async throws {
    let allowed = FakeNotificationSystem(.allowed)
    try await withApp(of: .owner, notifications: allowed) { app in
      for title in ["Done", "Moved", "Open"] { try app.household.receiveAssigned(title) }
      let ids = try ["Done", "Moved", "Open"].map { try app.household.task($0).id }
      // Assigned while the app was closed.
      let new = UUID()
      let kept = [notification(.reminder, ids[2]), notification(.assigned, new)]
      let news = notification(.done, ids[0])
      allowed.shown =
        [notification(.reminder, ids[0]), notification(.assigned, ids[0]), news]
        + [notification(.reminder, ids[1])] + kept
      try app.household.setCompleted(ids[0], true)
      try app.household.edit("Moved") { $0.list = .second }
      app.model.setActive(true)
      await app.model.notifications.opening?.value
      await app.model.notifications.tidying?.value
      #expect(allowed.shown == [news] + kept)

      // One that comes while the app is open shows by the same rule.
      let shows = ids.map { id in
        app.model.notifications.shows(NotificationContent(category: .reminder, task: id))
      }
      #expect(shows == [false, false, true])
      #expect(app.model.notifications.shows(NotificationContent(category: .assigned, task: new)))
      #expect(!app.model.notifications.shows(nil))
    }
  }

  @Test func aPayloadNamesItsTaskAndButtons() throws {
    let content = UNMutableNotificationContent()
    let task = UUID()
    content.categoryIdentifier = "REMINDER"
    content.userInfo = ["taskID": task.uuidString]
    #expect(NotificationContent(content) == NotificationContent(category: .reminder, task: task))
    content.userInfo = [
      "taskID": task.uuidString, "turn": "2026-12-25", "written": 1_798_000_000_000,
    ]
    let turn = PushTurn(day: try #require(Day("2026-12-25")), written: 1_798_000_000_000)
    #expect(
      NotificationContent(content)
        == NotificationContent(category: .reminder, task: task, turn: turn)
    )
    #expect(NotificationContent(UNNotificationContent()) == nil)

    let buttons = Dictionary(
      uniqueKeysWithValues: PushCategory.notificationCategories.map { category in
        (category.identifier, category.actions.map(\.title))
      }
    )
    #expect(
      buttons == [
        "REMINDER": ["Done", "In an hour", "Tomorrow at 8:00 AM"], "ASSIGNED": ["Done"],
        "DONE": [],
      ]
    )
  }

  @Test func aTapClosesSettingsAndNamesTheTask() async throws {
    try await withApp(of: .owner) { app in
      let task = UUID()
      app.model.openSettings(for: Self.alex)
      app.model.openTask(task)
      #expect(app.model.settings == nil)
      #expect(app.model.tapped == task)
    }
  }

  @Test func aTapLeavesHalfWrittenFeedbackOpen() async throws {
    try await withApp(of: .owner) { app in
      app.model.openSettings(for: Self.alex)
      let settings = try #require(app.model.settings)
      settings.openFeedback()
      let feedback = try #require(settings.feedback)
      feedback.message = "The sort button"
      app.model.openTask(UUID())
      #expect(app.model.settings === settings && app.model.tapped == nil)

      feedback.message = ""
      app.model.openTask(UUID())
      #expect(app.model.settings == nil && app.model.tapped != nil)
    }
  }
}
