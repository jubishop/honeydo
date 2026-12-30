import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Tasks' photos on both people's phones.
@Suite(.timeLimit(.minutes(5)))
struct PhotoTests {
  // Either person changes the photo of a task that Ann assigned, and both phones follow.
  @Test func aPhotoShowsOnBothPhonesAndSoDoItsReplacementAndRemoval() async throws {
    let (first, second) = try await samplePhotos()
    try await withPhones { server, ann, ben, other in
      try ann.add("Shelf", to: .second)
      try ann.edit("Shelf") { $0.photo = .set(first) }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] { try phone.expect(first, on: "Shelf") }

      ben.time.set(10)
      try ben.edit("Shelf") { $0.photo = .set(second) }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] { try phone.expect(second, on: "Shelf") }

      ann.time.set(20)
      try ann.edit("Shelf") { $0.photo = .remove }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.task("Shelf").photo == nil)
        #expect(try phone.photos().isEmpty)
      }
    }
  }

  // The task goes to the other phone at once, and its photo once it uploads.
  @Test func aPhotoTakenOfflineFollowsItsTask() async throws {
    let (photo, _) = try await samplePhotos()
    try await withPhones { server, ann, ben, other in
      ann.link.goOffline()
      try ann.add("Shelf", to: .second, photo: photo)
      #expect(await ann.sync() == .offline)
      try ann.expect(photo, on: "Shelf")
      ann.link.reconnect()
      #expect(await ann.engine.sync() == .synced)
      #expect(await ben.sync() == .synced)
      #expect(try ben.open(.second) == ["Shelf"])
      #expect(try ben.task("Shelf").photo == nil)
      #expect(try await server.settle(ann, ben, other) == [])
      try ben.expect(photo, on: "Shelf")
    }
  }

  // The photo stays on the phone that has it. The other person's, which heard of the task before its photo
  // came, fetches none while it is deleted, and does once it is back, whoever puts it back.
  @Test(arguments: [false, true])
  func aDeletedTaskPutBackHasItsPhotoOnBothPhones(isBackByBen: Bool) async throws {
    let (photo, _) = try await samplePhotos()
    try await withPhones { server, ann, ben, other in
      try ann.add("Shelf", to: .second, photo: photo)
      #expect(await ann.sync() == .synced)
      #expect(await ben.engine.sync() == .synced)
      ann.time.set(10)
      try ann.delete("Shelf")
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ann.photos() == [photo.address])
      #expect(try ben.photos().isEmpty)

      let phone = isBackByBen ? ben : ann
      phone.time.set(20)
      try phone.restore("Shelf")
      #expect(try await server.settle(phone, ann, ben, other) == [])
      for phone in [ann, ben, other] { try phone.expect(photo, on: "Shelf") }
    }
  }

  // Ann gives a task a photo that Ben, who hasn't heard, skips or takes back meanwhile. It is there again, on
  // each phone with its photo.
  @Test(arguments: [false, true])
  func aTaskThatComesBackForAChangeHasItsPhoto(isSkipped: Bool) async throws {
    let (photo, _) = try await samplePhotos()
    try await withPhones { server, ann, ben, other in
      try ann.add("Hall", to: .second)
      try ann.add("Shelf", to: .second)
      let hall = try #require(try ann.records().first { $0.string(.title) == "Hall" })
      try ann.edit("Shelf") {
        $0.repeats = RepeatRule(every: 3, .done(.day), zone: "America/Los_Angeles")
        $0.picked = hall.templateID
      }
      try ann.delete("Hall")
      let shelf = try ann.task("Shelf").id
      if !isSkipped { try ann.complete("Shelf") }
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      if isSkipped { try ben.skip("Shelf") } else { try ben.household.setCompleted(shelf, false) }
      ann.time.set(20)
      let changed = isSkipped ? "Shelf" : "Hall"
      try ann.edit(changed) { $0.photo = .set(photo) }
      if isSkipped { try ann.complete("Shelf") }
      for _ in 1...2 {
        #expect(try await server.settle(ben, ann, other) == [])
        for phone in [ann, ben, other] { try phone.household.settleProjects() }
      }
      for phone in [ann, ben, other] { try phone.expect(photo, on: changed) }
    }
  }

  // Ben takes the photo off Ann's phone with the task, she can't fetch it again, and she gets it back
  // once he shows the task.
  @Test func aTaskMadePrivateTakesItsPhotoOffTheOtherPhone() async throws {
    let (photo, _) = try await samplePhotos()
    try await withPhones { server, ann, ben, other in
      try ben.add("Gift", to: .second, photo: photo)
      #expect(try await server.settle(ben, ann, other) == [])
      try ann.expect(photo, on: "Gift")
      #expect(try await ann.fetch(photo) == 200)

      ben.time.set(10)
      try ben.edit("Gift") { $0.isPrivate = true }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.open(.second).isEmpty)
      #expect(try ann.photos().isEmpty)
      #expect(try await ann.fetch(photo) == 404)
      for phone in [ben, other] {
        try phone.expect(photo, on: "Gift")
        #expect(try await phone.fetch(photo) == 200)
      }

      ben.time.set(20)
      try ben.edit("Gift") { $0.isPrivate = false }
      #expect(try await server.settle(ben, ann, other) == [])
      try ann.expect(photo, on: "Gift")
    }
  }

  // Ann never gets the photo a task had while it was private, even if Ben shows the task before the
  // photo that replaces it uploads.
  @Test func aPhotoReplacedBeforeATaskIsShownNeverReachesTheOtherPhone() async throws {
    let (hidden, shown) = try await samplePhotos()
    try await withPhones { server, ann, ben, other in
      try ben.add("Gift", to: .second, isPrivate: true, photo: hidden)
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.photos().isEmpty)
      #expect(try await ann.fetch(hidden) == 404)

      ben.time.set(10)
      try ben.edit("Gift") {
        $0.photo = .set(shown)
        $0.isPrivate = false
      }
      #expect(await ben.engine.sync() == .synced)
      #expect(await ann.sync() == .synced)
      #expect(try ann.open(.second) == ["Gift"])
      #expect(try ann.task("Gift").photo == nil)
      #expect(try await ann.fetch(hidden) == 404)
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] { try phone.expect(shown, on: "Gift") }
      #expect(try await ann.fetch(hidden) == 404)
    }
  }

  // The photos the sample pictures become.
  private func samplePhotos() async throws -> (PreparedPhoto, PreparedPhoto) {
    (
      try await PhotoPreparation.photo(from: SamplePicture.ofTask),
      try await PhotoPreparation.photo(from: SamplePicture.fromLibrary)
    )
  }
}

extension TestPhone {
  // Expects the phone to show this photo of a task, and to hold no other.
  fileprivate func expect(
    _ photo: PreparedPhoto,
    on title: String,
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    #expect(try task(title).photo == .held(photo.address), sourceLocation: sourceLocation)
    #expect(try photos() == [photo.address], sourceLocation: sourceLocation)
    let jpeg = try store.read { db in try HeldPhotos.jpeg(photo.address, in: db) }
    #expect(jpeg == photo.jpeg, sourceLocation: sourceLocation)
  }

  // Asks the server for a photo as the phone's person, whatever the phone holds, and returns the
  // status it answers with.
  fileprivate func fetch(_ photo: PreparedPhoto) async throws -> Int {
    let path = SyncAPI.Path.photo(photo.address)
    let request = server.request("GET", path, member: try store.member())
    return try await link.send(request).1.statusCode
  }
}
