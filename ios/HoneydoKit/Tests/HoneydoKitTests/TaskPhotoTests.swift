import AppSync
import AppSyncPhone
import CoreGraphics
import Foundation
import GRDB
import HoneydoSync
import Testing

@testable import HoneydoKit

// A task's photo, on a phone that Alex uses.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TaskPhotoTests {
  @Test func addsChangesAndRemovesAPhoto() async throws {
    let (first, second) = try await samplePhotos()
    try withHousehold { household, _ in
      var draft = TaskDraft(list: .owner)
      draft.title = "Dishes"
      draft.photo = .set(first)
      try household.add(draft)
      #expect(
        try household.record("Dishes").latestFields == [.title, .list, .position, .photo]
      )
      #expect(try household.task("Dishes").photo == .held(first.address))
      #expect(try household.jpeg(first.address) == first.jpeg)

      try household.edit("Dishes") { $0.photo = .set(second) }
      #expect(try household.record("Dishes").latestFields == [.photo])
      #expect(try household.task("Dishes").photo == .held(second.address))

      try household.edit("Dishes") { $0.photo = .remove }
      #expect(try household.record("Dishes").latestFields == [.photo])
      #expect(try household.record("Dishes").value(.photo) == .null)
      #expect(try household.task("Dishes").photo == nil)
    }
  }

  @Test func whoeverMayEditATaskMayChangeItsPhoto() async throws {
    let (photo, _) = try await samplePhotos()
    try withHousehold { household, _ in
      try household.receiveAssigned("Cake")
      try household.add("Trash", to: .second)
      try household.receiveSams("Dentist")
      for title in ["Cake", "Trash"] {
        try household.edit(title) { $0.photo = .set(photo) }
        #expect(try household.task(title).photo == .held(photo.address))
      }
      #expect(throws: Household.Failure.notAllowed) {
        try household.edit("Dentist") { $0.photo = .set(photo) }
      }
      #expect(try household.task("Dentist").photo == nil)
    }
  }

  // Assigning a task takes its photo along.
  @Test func anAssignedTaskKeepsItsPhoto() async throws {
    let (photo, _) = try await samplePhotos()
    try withHousehold { household, _ in
      try household.add("Gift", isPrivate: true)
      try household.edit("Gift") {
        $0.photo = .set(photo)
        $0.list = .second
      }
      #expect(try household.task("Gift").photo == .held(photo.address))
      #expect(try household.task("Gift").assignedBy == .owner)
    }
  }

  // A form shows what it will save, and closing it leaves the task as it was.
  @Test func theFormTakesAndRemovesAPhoto() async throws {
    let (photo, _) = try await samplePhotos()
    try await withAsyncHousehold { household in
      let model = opened(household)
      model.add()
      let new = try #require(model.form)
      new.draft.title = "Dishes"
      await new.openPhoto { SamplePicture.ofTask }
      #expect(new.photo == .new(photo))
      new.removePhoto()
      #expect(new.photo == nil && new.draft.photo == nil)
      await new.openPhoto { SamplePicture.ofTask }
      new.save()
      #expect(try household.task("Dishes").photo == .held(photo.address))

      model.open(try household.task("Dishes"))
      let edited = try #require(model.form)
      #expect(edited.photo == .held(photo.address) && !edited.hasChanges)
      edited.removePhoto()
      #expect(edited.photo == nil && edited.hasChanges)
      #expect(try household.task("Dishes").photo == .held(photo.address))
      edited.save()
      #expect(try household.task("Dishes").photo == nil)
    }
  }

  // The form keeps the photo it had, and what the person typed.
  @Test func aPictureThatCannotOpenSaysSo() async throws {
    let (photo, _) = try await samplePhotos()
    try await withAsyncHousehold { household in
      let model = opened(household)
      model.add()
      let form = try #require(model.form)
      form.draft.title = "Dishes"
      await form.openPhoto { SamplePicture.ofTask }
      let pictures: [Result<Data?, URLError>] = [
        .success(Data("not a picture".utf8)), .success(nil), .failure(URLError(.timedOut)),
      ]
      for picture in pictures {
        await form.openPhoto { try picture.get() }
        #expect(form.failure == "That photo couldn't be opened. Try another.")
        #expect(form.photo == .new(photo) && form.canSave)
        form.failure = nil
      }
    }
  }

  // Saving meanwhile would leave the photo out.
  @Test func theFormWaitsForAPictureBeforeItSaves() async throws {
    try await withAsyncHousehold { household in
      let model = opened(household)
      model.add()
      let form = try #require(model.form)
      form.draft.title = "Dishes"
      let (reads, read) = AsyncStream.makeStream(of: Void.self)
      let opening = Task {
        await form.openPhoto {
          for await _ in reads {}
          return SamplePicture.ofTask
        }
      }
      await until { form.isOpeningPhoto }
      #expect(!form.canSave)
      form.save()
      #expect(model.form != nil)
      read.finish()
      await opening.value
      #expect(form.canSave && form.photo != nil)
    }
  }

  // The form holds changes from when a picture is picked, so a swipe can't close it and lose the
  // picture while it is read.
  @Test func aPictureBeingReadIsAChange() async throws {
    try await withAsyncHousehold { household in
      try household.add("Dishes")
      let model = opened(household)
      model.open(try household.task("Dishes"))
      let form = try #require(model.form)
      #expect(!form.hasChanges)
      await form.openPhoto {
        #expect(await form.hasChanges)
        return nil
      }
      #expect(form.failure != nil && !form.hasChanges)
    }
  }

  // The other person's photo can reach the phone, or change, while the form is open.
  @Test func anOpenFormFollowsTheTasksPhotoUntilThePersonChangesIt() async throws {
    let (first, second) = try await samplePhotos()
    try await withAsyncHousehold { household in
      try household.receiveAssigned("Cake", [.photo: .string(first.address)])
      let model = opened(household)
      let cake = try household.task("Cake")
      // It hasn't arrived yet.
      #expect(cake.photo == nil)
      model.open(cake)
      let form = try #require(model.form)
      #expect(form.photo == nil)
      try household.hold(first)
      await until { form.photo == .held(first.address) }
      #expect(!form.hasChanges)
      form.draft.title = "Birthday cake"
      form.save()
      #expect(try household.task("Birthday cake").photo == .held(first.address))

      model.open(try household.task("Birthday cake"))
      let edited = try #require(model.form)
      await edited.openPhoto { SamplePicture.fromLibrary }
      try household.edit("Birthday cake") { $0.photo = .remove }
      await until { model.list?.open.first?.photo == nil }
      #expect(edited.photo == .new(second))
      edited.save()
      #expect(try household.task("Birthday cake").photo == .held(second.address))
    }
  }

  @Test func loadsPhotosAtTheSizeTheyShow() async throws {
    let (first, second) = try await samplePhotos()
    try await withAsyncHousehold { household in
      try household.hold(first)
      let photos = TaskPhotos(household: household)
      let held = TaskPhoto.held(first.address)
      #expect(photos.image(of: held, .thumbnail) == nil)
      let thumbnail = try #require(await photos.load(held, .thumbnail))
      #expect(thumbnail.width == 200 && thumbnail.height == 400)
      #expect(photos.image(of: held, .thumbnail) === thumbnail)
      let full = try #require(await photos.load(held, .full))
      #expect(full.width == 400 && full.height == 800)
      #expect(await photos.load(.new(second), .full)?.width == 800)
      #expect(await photos.load(.held(second.address), .thumbnail) == nil)
    }
  }

  private func opened(_ household: Household) -> ListModel {
    let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
    model.start()
    return model
  }
}

// The photos the sample pictures become.
private func samplePhotos() async throws -> (PreparedPhoto, PreparedPhoto) {
  (
    try await PhotoPreparation.photo(from: SamplePicture.ofTask),
    try await PhotoPreparation.photo(from: SamplePicture.fromLibrary)
  )
}

extension Household {
  fileprivate func jpeg(_ address: String) throws -> Data? {
    try store.read { db in try HeldPhotos.jpeg(address, in: db) }
  }

  // Has a photo reach the phone.
  fileprivate func hold(_ photo: PreparedPhoto) throws {
    try store.writer.write { db in try HeldPhotos.keep(photo.jpeg, address: photo.address, in: db) }
  }
}
