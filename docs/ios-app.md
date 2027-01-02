---
status: current
---

# iPhone app guide

The native iPhone app in `ios/`, in Swift and SwiftUI for iOS 27, follows
[Groceries' iPhone app](https://github.com/jubishop/groceries/blob/main/docs/ios-app.md)
as the [architecture](architecture.md#groceries-stack--2026-12-25) decided.
[`ios/AGENTS.md`](../ios/AGENTS.md) holds its coding rules. It keeps both lists on
its own database, syncs them with the server, and shows the server's
notifications.

Everything here runs from the repository root on the command line, without
opening Xcode. It needs macOS 27 with Xcode 27 or later and an iOS 27
Simulator runtime, which `xcodebuild -downloadPlatform iOS` installs.

## Layout

| Path | Contents |
| --- | --- |
| `ios/Honeydo.xcodeproj` | The Honeydo app, the HoneydoAppTests and HoneydoUITests targets, and the shared Honeydo scheme. |
| `ios/Config/` | The `.xcconfig` build settings. |
| `ios/Honeydo/` | The app target: the app lifecycle, its SwiftUI views, assets, and `Info.plist`. |
| `ios/Icons/` | The script that draws the [app icons](#app-icons). |
| `ios/HoneydoAppTests/` | Hosted tests, which run inside Honeydo Dev. |
| `ios/HoneydoUITests/` | XCUITest UI tests. |
| `ios/HoneydoKit/` | A local Swift package of the app's logic: `Sources/HoneydoKit` and `Tests/HoneydoKitTests`. |
| `ios/Honeydo.xctestplan` | The scheme's test plan, which the checks run. |
| `ios/Screenshots.xctestplan` | The test plan that takes the [screenshots](#screenshots). |
| `ios/build/` | Build output from the commands below. Git ignores it. |

`Honeydo/`, `HoneydoAppTests/`, and `HoneydoUITests/` are synchronized folders:
a file added on disk joins its target with no `project.pbxproj` change. The
Honeydo scheme builds the app, and its test plan tests HoneydoKit, the hosted
tests, and the UI tests. HoneydoKit builds for macOS as well as iOS, so
`swift test` runs its tests on the Mac. It depends on the
[shared package](development-workflow.md#shared-package) and the
[`app-sync` bundle](app-sync/README.md)'s phone package, and the
[harness](development-workflow.md#harness) runs it beside the server.

## Screens

The [product brief](product-brief.md) decides what each person can do with a
task. The agent chose how on 2026-12-26, for
[jubishop/honeydo#9](https://github.com/jubishop/honeydo/issues/9):

- **The lists:** the app opens to the person's own list. The other person's has the
  same circles, swipes, and dragging (agent, for
  [jubishop/honeydo#48](https://github.com/jubishop/honeydo/issues/48)).
- **The title** at the top names the list that shows, and a tap on it opens a menu
  of both, with a check on that one, as the owner
  [decided](product-brief.md#the-other-list-behind-the-title--2026-12-27). It is a
  `Menu` of the app's own, which cuts a long title short: iOS's title menu instead
  moves the buttons beside one into another menu, and often doesn't tell VoiceOver
  that it opens a menu (agent, 2026-12-27, for
  [jubishop/honeydo#81](https://github.com/jubishop/honeydo/issues/81)). It is in the
  exact middle of the bar at every text size while the gear and the plus button are
  the only others. A second button on the right pushed it over 60 points to the left
  from the xxLarge size up (2027-01-01, for
  [jubishop/honeydo#161](https://github.com/jubishop/honeydo/issues/161)).
- **A tap** opens a task's form, whoever's it is. A swipe left deletes a task, as does
  a button in the form, or skips to the next turn of one that has any. Both ask
  first, in the words of HoneydoKit's `DeletionQuestion` and `SkipQuestion`, which
  says when that turn comes (2026-12-28, for
  [jubishop/honeydo#108](https://github.com/jubishop/honeydo/issues/108)).
- **Deleted tasks** wait in a collapsed Recently Deleted group below Completed. An
  arrow, which VoiceOver also offers as an action of the row, puts one back. A tap
  on its title does nothing (agent, for
  [jubishop/honeydo#49](https://github.com/jubishop/honeydo/issues/49)). A swipe
  offers to permanently delete it, which asks first and which VoiceOver offers too
  (2026-12-29, for
  [jubishop/honeydo#124](https://github.com/jubishop/honeydo/issues/124)).
- **Assigning** is choosing the other person's list in the form, and choosing
  one's own makes a task one's own. A completed task has to be put back first.
- **Private** is in the form only while it has one's own list, and not for a task
  that the other person assigned.
- **Completed tasks** show the latest completed first. A row says "Done by" and
  who, or "Done by you", when that wasn't the person whose list it is on.
- **A due date** begins at today, and its time at the next hour, or at 9:00 AM on
  another day. Each picker opens beneath its row in the form rather than in a
  popover, which would bring the keyboard back as it closes.
- **Starts,** a menu above the due date, picks Now, On a Date, or Someday. Someday
  leaves only a line beneath it that says what goes, and a warning when that ends a
  template (agent, 2026-12-31, for
  [jubishop/honeydo#155](https://github.com/jubishop/honeydo/issues/155)). A
  template's start date has a switch instead.
- **A start date** has its rows below that and works as the due date does, but begins at
  tomorrow, since a task that starts today waits for nothing. The pickers offer no
  start after the due date, and turning either date or its time on keeps to that.
  Edits on two phones can still merge into one, which the form shows as it is
  (agent, for [jubishop/honeydo#42](https://github.com/jubishop/honeydo/issues/42)).
- **Tasks still to start** wait in a collapsed Upcoming group below the list, and
  each says when it starts, to VoiceOver too. `ListModel` sleeps until the next
  one starts, a repeating task's next turn comes, or a deleted task's 30 days end,
  and then shows the lists again, so each happens while the app is open. It also
  does so when the day, the clock, or the time zone changes.
- **Someday** is a collapsed group between Upcoming and Completed, whose tasks a long
  press picks up to drag as on the list. A swipe right shows an archive box on a task
  that can go in, and an arrow up on one there. A full swipe does the same at once,
  since the other undoes it. VoiceOver offers both as actions of the row (agent,
  2026-12-31, for
  [jubishop/honeydo#155](https://github.com/jubishop/honeydo/issues/155)).
- **Repeat** sits below the dates, with what it comes to in words beneath it, such
  as "Due every Tuesday and Friday." A schedule begins at every week on the
  task's own weekday, and another unit at the task's own date. The last day left
  can't be taken back. The row for how often opens two wheels, and Add Date a
  calendar, beneath it (agent, 2026-12-26, as are the next two, for
  [jubishop/honeydo#43](https://github.com/jubishop/honeydo/issues/43)).
- **A repeating task's row** ends with the repeat symbol, and VoiceOver says
  "Repeats". In Completed it says the day it was last done, and by whom as other
  tasks do. Its circle puts that back, and it has no swipe, since the task itself
  is in another group.
- **The Schedule row** of "After it's done" pushes the list to pick from, with a search
  at its top. Picking goes back to the form, whose words beneath Repeat then say what
  comes and where the chain ends (agent, 2026-12-29, as are the next two, for
  [jubishop/honeydo#105](https://github.com/jubishop/honeydo/issues/105)).
- **A template's row** in Upcoming has a dashed circle, which VoiceOver passes over, and
  says "Template" to it. A tap opens the template's form, or its tasks for a project's.
  It has no swipe. Its form's days are wheels, such as "That day" or "2 days after",
  since it has no dates to show on a calendar.
- **Comes Again** in an entry's form opens its template, and a row of the template's form
  opens each task or template that schedules it. The other form takes the place of the
  one that is open, which asks first if it has changes.
- **History,** a row in the task's form, opens each time it was done, the latest
  first, and each turn left unfinished with something checked. A tap on an entry
  with items unfolds them, as VoiceOver's double tap does. VoiceOver reads its day,
  time, and count, and whether it was finished (agent, 2026-12-27, for
  [jubishop/honeydo#78](https://github.com/jubishop/honeydo/issues/78)).
- **Large text:** at the accessibility text sizes, the form's menus of choices, List
  and "If one is missed", become rows beneath their label, since a menu's button
  would cut a long choice short (agent, 2026-12-27, for
  [jubishop/honeydo#61](https://github.com/jubishop/honeydo/issues/61)). Starts stays a
  menu, since its choices show whole at every size (agent, 2026-12-31).
- **Links in the note** are underlined in the accent color, and a long press on one
  puts the cursor there. VoiceOver offers to open each as an action of the note,
  and a double tap edits the note. The form says when nothing on the phone could
  open one, such as an email address with no app for it. SwiftUI's own field shows
  no links, so `NoteField.swift` uses UIKit's (agent, 2026-12-27, for
  [jubishop/honeydo#75](https://github.com/jubishop/honeydo/issues/75)).
- **A photo** shows whole in the form, where a tap opens it full screen to zoom,
  and as a small square, filled, beside the task's title. The form's photo menu
  takes, picks, replaces, or removes it (agent, 2026-12-26, for
  [jubishop/honeydo#12](https://github.com/jubishop/honeydo/issues/12)).
- **A checklist's count,** such as "2 of 5", sits at the right of a task's row, or
  beneath the title at the accessibility text sizes. A tap unfolds the items
  beneath, and `ListModel` keeps which tasks are unfolded until the app closes. The
  items are part of their task's row, so dragging takes them along and drops
  nothing among them (agent, 2026-12-27, as is the next one, for
  [jubishop/honeydo#47](https://github.com/jubishop/honeydo/issues/47)).
- **The form's Checklist** sits below the list. A long press on an item's handle
  drags it, and a swipe removes it. VoiceOver offers both as actions of the item.
  While the form is open, it shows the checks that the other person makes, but
  their other changes to the items only once it opens again.
- **A project's row** has the project's count, such as "1 of 3", and a chevron where a
  checklist's count would be. A tap pushes `ProjectView`, whose top row says when the
  project is due and opens its form, and whose other rows are the list's own. They
  drag and swipe as there, but not into Someday. A project that is hidden, deleted, or
  erased while it is open closes (agent, 2026-12-28, as are the next two, for
  [jubishop/honeydo#77](https://github.com/jubishop/honeydo/issues/77)).
- **The form's Task / Project switch** shows only for a new task that isn't being
  added to a project. The List menu names each project beneath its list with a folder
  symbol, and picking one takes the dates, Repeat, timed notifications, and Private
  out of the form. A project itself can go only on a list.
- **A task of a project** shows in the project alone, so a notification's tap opens the
  project and then the task's form. A deleted one says "In" and its project's name in
  Recently Deleted.
- **Notification switches** sit under "Notify", or "Notify Sam" for a task on
  Sam's list, with "When it's done" under "Notify Me". "When it starts" and "When
  it's due" say so when the task lacks the time they need. Assigning a task back
  starts them off, and choosing one's own list again brings back what they were.
  Any other move between the lists leaves them as they are (agent, 2026-12-26, for
  [jubishop/honeydo#13](https://github.com/jubishop/honeydo/issues/13)).
- **"Until it's done"** sits below those two, with "First" and "Remind every" beneath it
  while it is on, and what the reminders come to in words below the section. The wheels of
  "Remind every" and of Repeat are one view, `IntervalRow`. "First" offers only times still
  ahead, since one that has passed notifies nobody, and goes once a date says when to begin
  (2027-01-01, for
  [jubishop/honeydo#163](https://github.com/jubishop/honeydo/issues/163), as the
  [brief](product-brief.md#reminders-until-a-task-is-done--2027-01-01) decides).

The agent chose how the app shows sync the same day, for
[jubishop/honeydo#10](https://github.com/jubishop/honeydo/issues/10), as
Groceries does where it has the same screen:

- **First launch** asks the server for the two people's names, then which of them
  uses the phone. Until the names arrive, the screen says that the phone is
  offline or can't reach the server, and the app tries again every five seconds.
- **A notice** below the lists says that the phone is offline or can't reach the
  server, and how many edits wait to sync. While all is well, nothing about sync
  shows.
- **Settings,** from the gear at the top, changes who uses the phone. It stays
  open while the phone syncs first, and when that fails, says that the phone is
  still the first person's.
- **Send Feedback,** last in Settings, opens a form for a message and up to three
  screenshots (agent, 2026-12-26, for
  [jubishop/honeydo#14](https://github.com/jubishop/honeydo/issues/14)).
- **An old build,** once the server stops serving it, shows only that the app
  needs an update and a button that opens TestFlight. Its unsent edits wait on
  the phone.

It chose how the app handles notifications the same day, for
[jubishop/honeydo#13](https://github.com/jubishop/honeydo/issues/13):

- **Permission:** iOS asks once someone picks who they are, not at first launch,
  when the app can't yet say whose tasks it would notify about.
- **When they're off,** Settings says so, above a button that opens the app's
  page in the iPhone's Settings. The lists say nothing.
- **A tap** on a notification opens its task, on its list, once the phone has it.
  A form with unsaved changes, or half-written feedback, stays open instead.
- **Its buttons** write the edit and sync it without opening the app. Offline,
  the edit goes in a background task that iOS runs once the phone has a network,
  or when the app next opens.
- **The badge** follows the phone's own copy while the app is open, midnight
  included, and the server's pushes while it is closed.

## Variants

The Debug configuration builds Honeydo Dev, and the Release configuration
builds Honeydo. Xcode builds local packages without optimization only under a
configuration named Debug, so the names stay Debug and Release.

| Setting | Honeydo Dev (Debug) | Honeydo (Release) |
| --- | --- | --- |
| Bundle ID | `com.artisanalsoftware.Honeydo.dev` | `com.artisanalsoftware.Honeydo` |
| Runs on | The Simulator | iPhones, through TestFlight |
| Server | `http://localhost:3100` | `https://honeydo.jubishop.com` |
| App key | The local server's development key | From `Config/AppKey.xcconfig`; see [app key](#app-key) |
| Push environment | Apple's sandbox | Production |
| Icon | `DevAppIcon`, light honey | `AppIcon`, honey |

`Config/Base.xcconfig` holds the shared settings, `Dev.xcconfig` and
`Release.xcconfig` the variant values, and `Honeydo.xcconfig`,
`HoneydoAppTests.xcconfig`, and `HoneydoUITests.xcconfig` the target settings.
`Config/Version.xcconfig` holds the marketing version, and local builds are
build 1. The app target's Record Git Commit build phase writes the commit's
full SHA to the built `Info.plist` as `GitCommit`. Both variants target iOS 27
on iPhone, in portrait only.

`Honeydo/Info.plist` passes the variant, server, app key, and push environment to
the app, which reads them and the build's own values through HoneydoKit's
`AppConfiguration` and stops at launch when one is missing or invalid. Xcode
preprocesses that file, so Dev's local networking exception sits in an
`#if HONEYDO_DEV` block.

## App key

Every request to the server carries the app key, as the
[app key gate](architecture.md#app-key-gate--2026-12-25) decided. Dev uses
`honeydo-local-development-key`, which a
[local server](development-workflow.md#server) runs with and the production
server never will, so it is committed. The production key never
enters this public repository: a Release build reads `HONEYDO_APP_KEY` from
`ios/Config/AppKey.xcconfig`, which Git ignores, or from a setting on the
`xcodebuild` command line, which takes precedence:

```text
HONEYDO_APP_KEY = <the production key>
```

[`bin/testflight`](development-workflow.md#releasing-the-app) passes the key to
the archive from `~/.config/honeydo/build.env`. The key uses only letters,
digits, and `-._~`, as `openssl rand -hex 32` makes one: an `.xcconfig` file
ends a value at two slashes, so a key in base64's alphabet could arrive cut
short. The app target's Check App Key build phase runs only when archiving, and
fails the archive when the key is empty or has any other character, which
`AppConfiguration` would reject at launch, so no build for testers lacks a
usable key. Release builds for the Simulator, such as the checks', need no key.

## App icons

`swift ios/Icons/generate-app-icons.swift` draws both app icons into
`Honeydo/Assets.xcassets`: a white honeycomb cell whose outline runs on into a
checkmark, on honey, `#D07C00`, for Honeydo, and on the lighter dark-mode
accent, `#FFC24D`, for Honeydo Dev. After changing the drawing, run it and
commit the images. Each is one opaque 1024-pixel PNG, since App Store Connect
rejects an icon with an alpha channel, and iOS rounds the corners.
`HONEYDO_APP_ICON` in each variant's `.xcconfig` file picks the variant's icon.
The drawing isn't an SF Symbol, since Apple's SF Symbols license excludes app
icons.

## Local database

HoneydoKit's `AppDatabase` opens a GRDB `DatabasePool` at
`Application Support/Database/Honeydo.sqlite` and runs its migrations at launch.
They make and change every table in the database, using the
[`app-sync` bundle's helpers](app-sync/README.md#its-database) for the tasks' and
sync's own. The bundle never migrates the database, and its
`PhoneStore` refuses to open on one whose migrations left out something it
needs. The app gives it iOS's `identifierForVendor`, by which it tells
[a copy of another phone's database](app-sync/README.md#a-phone-set-up-from-anothers-backup).
What sync's own tables hold changes only in Project Starter, as the sync
engine does. When the database can't open, the app shows why instead of its
lists. Tests open their own database in a temporary directory.

iOS can launch the app before the phone's first unlock after a restart, as for a
notification's button. Nothing can read the database then, and SQLite answers 23,
authorization denied. HoneydoKit's `AppLaunch` waits, reporting nothing, and tries
again when iOS says that the phone is unlocked, when someone opens the app, and
when a notification or the background task needs the database.

## Sync

`AppModel` is the app's state at the top. It makes the
[`app-sync` bundle](app-sync/README.md#the-phone)'s `SyncEngine` for the
household's `PhoneStore`, and the bundle's `SyncModel` decides when that runs and
what the app says about it. `HoneydoApp` gives it an `HTTPTransport`: URLSession,
or for a UI test the in-process `FakeServer`.

- **The two people's names** come from the server's `GET /v1/people` through
  `ServerRequest`, and the `personNames` table keeps the last answer. The app
  asks at each launch until the server answers once, trying again only when it
  next becomes active, but every five seconds on a phone that has no names yet.
- **Changing who uses the phone** is the bundle's `engine.change(to:)`, which
  `SettingsModel` runs. The lists then start over as the other person's.

Dev syncs with the [local server](development-workflow.md#server), which has to be
running; without it the first launch stays at "Can't Reach the Server".

## Repeating tasks

The [sync design](sync-design.md#repeating-tasks--2026-12-26) says what a repeating
task holds and what each action writes. The shared package's `RepeatRule` works
out every date.

- **`TaskItem`** gives the turn the task is on as of the time its list is read,
  which can be later than the dates last written.
- **`TaskDraft`** works out what each change in the form does to later turns, and as
  it is saved, compares the turn with the one the form opened with. The words under
  Repeat are about later turns.
- **`AppModel`** checks off each of the person's repeating tasks that something else
  completed as an ordinary one, whenever the database gets one.
- **`TaskHistory.swift`** makes the history's entries, and works out those of the
  turns that made way for the next, which the
  [sync design](sync-design.md#what-was-checked-off--2026-12-27) describes.
- **`RepeatForm.swift`** holds what the form's Repeat section does, and
  `RepeatText.swift` its words.

## Tasks that schedule another

The [sync design](sync-design.md#templates-and-entries--2026-12-29) says what a template
and its entries hold and what each action writes. The shared package's `Pick` and
`TemplateDates` work out every date.

- **`Chains`** has every entry and template that the phone holds, and works out which
  templates last, what each schedules, and when each could come next.
- **`TaskRelations.swift`** works out from those what a list says of its tasks: which
  come again, what schedules each template, and the rows of Upcoming in order. It does
  no work while there are no templates.
- **`Templates.swift`** makes a template from a task and an entry from a template, and
  `Entries.swift` completes, skips, deletes, and puts back entries.
- **`KeptNext.swift`** keeps the next entry of one that is gone for good, though someone put
  that back meanwhile, as each sync ends.
- **`ChainPrivacy.swift`** hides and shows all that picks link. `AppModel` settles what
  two phones' edits left partly hidden, and makes the entry that a check-off or skip was
  left without, whenever the database gets either.
- **`ScheduleForm.swift`** holds what the form's Schedule row, its list, and a template's
  dates do. A template's `TaskItem` and `TaskDraft` have dates as if its wait ended on
  `Day.that`, so the form works with them as with a task's.

## Projects

The [sync design](sync-design.md#projects--2026-12-28) says what a project and its
tasks hold and what each action writes.

- **`HeldTask`** is a task's record with those that say where it shows: the project it
  is in, or a project's own tasks. Everything that reads or edits a task begins with
  one, so a repeating project's turns, checks, and history work as a repeating task's.
- **`Projects.swift`** decides where a task shows, and writes the copies of its project
  that a task holds. `AppModel` writes those that differ whenever the database gets
  any, as when the other person moved the project meanwhile.
- **`ListModel.path`** holds the project that is open. Adding a task there puts it in
  that project.

## Checklists

The [sync design](sync-design.md#checklists--2026-12-26) says what an item holds
and what each action writes.

- **`Checklists.swift`** reads a task's items and writes what the person changes.
- **`ChecklistForm.swift`** holds what the form's Checklist section does. Its
  `checks` are those of the saved items, which count at once and follow the
  database, while `TaskDraft` has the items as they will be saved.
- **Return** passes the row being typed in on to the next item, and the finished one
  gets a new row above it, so the keyboard never moves. Moving it to a new row took
  about 80 milliseconds in a Release build on an M5 Pro, and lost letters typed
  meanwhile. The field's text changes as the key arrives, since a change in
  SwiftUI's next update mixed up letters typed before it (2026-12-27, for
  [jubishop/honeydo#66](https://github.com/jubishop/honeydo/issues/66)).
- **A drag** gives new rows to the items that the dragged one passed, so SwiftUI
  replaces those instead of moving any. The row being typed in stays, for the
  keyboard to, so an item that passes it takes a new row instead, which fades in.
  Before, SwiftUI at times gave each row the text of the item now at that row's old
  place, though UIKit had moved the rows right and the form's data was right. That
  was 9 of 160 drags in UI tests on a busy Mac, and 3 of about 100 with animations
  on. A plain SwiftUI form with none of Honeydo's code does it too. The lists of
  tasks, whose rows hold no fields, never did it in 185 drags (2026-12-28, for
  [jubishop/honeydo#83](https://github.com/jubishop/honeydo/issues/83)).
- **While the last item is typed in,** the form shows Add Item between it and the
  keyboard. iOS alone puts the field just above the keyboard, and UIKit scrolls a
  list while a dragged item is held within about 54 points of its visible bottom. So
  the form slid away under an item dragged to the end, to rows that refuse a drop:
  0 of 8 such drags worked, whether the last item, another, or the title had the
  keyboard, and 0 of 2 in a plain SwiftUI form. A margin below the form's content
  didn't help. A row that close to the edge for another reason still needs the form
  scrolled first (iOS 27.3 Simulator, 2026-12-28, for
  [jubishop/honeydo#87](https://github.com/jubishop/honeydo/issues/87)). So does a last
  item over half as tall as its row is wide, for which the form leaves Add Item alone:
  both might not fit above the keyboard, and scrolling to Add Item hid the cursor of
  someone typing at the item's start, as on an iPhone SE at the largest ordinary text
  size.
- **`Position`** gives items their keys, as it does tasks.

## Photos

A task's `photo` field names a JPEG that the bundle's `HeldPhotos` keeps in the
phone's database, and sync
[uploads, fetches, and deletes](sync-design.md#photos) it.

- **Making one:** `PhotoPreparation` shrinks the whole picture, upright, to at
  most 1,600 pixels on its long side and 1 MiB, and leaves out the original's
  metadata, such as where it was taken. `TaskFormModel` holds it until the form
  is saved, which waits for a picture still being read, as from iCloud.
- **Showing one:** `TaskPhotos` decodes photos at the size they show. A task shows
  none until its photo has reached the phone, and an open form follows the
  task's photo until the person changes it.
- **The camera:** the Simulator has none, so no test or manual run there covers
  taking a photo. The form offers it only where the phone has a camera.

## Notifications

The [server sends every one](sync-design.md#sending-notifications--2026-12-25).
HoneydoKit's `NotificationsModel` holds what the app does about them, on the
`NotificationSystem` protocol: `SystemNotifications` in the app target is iOS's,
and `FakeNotificationSystem` is for tests. `AppDelegate` passes it iOS's
callbacks, which have to be in place before launch ends, since iOS may launch the
app in the background for a button or the background task.

A button pressed while the [database can't be read](#local-database) waits in
`HeldActions.json` beside it, so its edit is made even if iOS ends the app first.
That file has no protection of its own and names the task only by its ID, and a
repeating one's turn by its date and when that was written. The edit
is made as of when the button was pressed, so a snooze counts from then.

`HONEYDO_APS_ENVIRONMENT` in each variant's `.xcconfig` file sets both the
`aps-environment` entitlement in `Config/Honeydo.entitlements` and the
environment the app registers with, since a token works in only one. The
background task's identifier is the bundle ID with `.sending` after it.

## Sentry

HoneydoKit's `SentryReporter` starts Sentry through
[AppTelemetry](../Packages/AppTelemetry/README.md) as the app launches, in the
`honeydo-ios` project. Only a Release build on a phone reports: Dev, and any
build in the Simulator, never starts Sentry.

The app starts, Sentry first, in `AppDelegate`'s
`application(_:willFinishLaunchingWithOptions:)`, not in `HoneydoApp.init`,
where Sentry would take a background launch for one on screen and
[report fatal hangs that never happened](../Packages/AppTelemetry/README.md#use).
Dev stops at launch when it would start that early, so the UI tests catch a
move back.

- **What it reports:** crashes, fatal hangs, and MetricKit's diagnostics, which
  AppTelemetry sets up, a launch that couldn't open the database, a notification's
  button that couldn't be kept until it opened, and each problem that sync,
  notifications, or the request for the names meets, once a launch: a refused or
  rejected request, an answer it couldn't read, or a failure on the phone, such as
  a push token that Apple refused. Being offline isn't one.
- **What it leaves out:** anyone's name and anything in a task. The user is only
  the ID of whoever uses the phone. An error goes by its domain and code, since its
  description could quote the database. A crash keeps its type, signal, and
  stacks and loses its reason and
  [other text](../Packages/AppTelemetry/README.md#decisions). A sync problem says
  only the request's path, status, and error code, or the record's type and why
  the server rejected it. Breadcrumbs of screens and taps lose their titles and
  labels, and requests leave none, since the app makes them all the while.
- **Feedback** goes as Sentry user feedback, with its screenshots, which can show
  tasks, shrunk as a task's photo is. It asks for no name or email, since the
  user's ID says who sent it. The phone keeps feedback sent offline until it is
  back online. A build that doesn't report shows the form but can't send.

## Checks

`bin/check --full` on a Mac with Xcode checks the app with
`bin/check-ios --landing`, which fails on any warning, failed or skipped test,
or runtime diagnostic, such as a priority inversion; see
[Swift checks](development-workflow.md#swift-checks). Run that alone to skip
everything else, or without `--landing` to run every UI test.

The test plan runs the UI tests, and no others, in parallel: Xcode hands each
clone of the check's Simulator one whole test class at a time. So a UI test
uses nothing other clones could reach on the Mac, such as a fixed port or a file
outside the Simulator, and test classes stay short.

## Run one test

HoneydoKit on the Mac, by suite or by test:

```sh
swift test --package-path ios/HoneydoKit \
  --scratch-path ios/build/HoneydoKit --filter AppConfigurationTests
```

In the Simulator, name the target and suite with `-only-testing`, such as
`HoneydoKitTests/AppConfigurationTests`, `HoneydoAppTests`, or
`HoneydoUITests/LaunchTests`:

```sh
bin/test-ios -only-testing:HoneydoUITests/LaunchTests
```

It makes and deletes its own Simulator, on the second Mac when a lane there is
free. See [focused runs](ios-app/README.md#focused-runs) for its other options,
such as testing an older revision or repeating a test.

UI tests launch Honeydo Dev with environment settings that only Dev reads:
`HONEYDO_FRESH_DATA=1` empties its database first, as at first launch,
`HONEYDO_LOCKED=1` fails the first try at it, as before the phone's first unlock,
`HONEYDO_NOW` fixes its time, in milliseconds since the Unix epoch, and
`HONEYDO_FAKE_SERVER` replaces the network with an in-process server, so no UI
test needs a real one. The photo library then gives a made-up picture, and Send
Feedback sends nowhere. The server names the two people Alex and Sam, and is one
of:

| Value | The server |
| --- | --- |
| `accepting` | Accepts every edit and holds no other phone's tasks. |
| `sample-tasks` | Does the same, and holds made-up tasks and a photo as if Sam's phone had sent them. |
| `sample-projects` | Does the same, and holds made-up projects. |
| `showcase` | Does the same, and holds a made-up household that shows every feature, for the [screenshots](#screenshots). |
| `offline` | Can't be reached, since the phone has no connection. |
| `update-required` | No longer serves this build. |

`HONEYDO_NOTIFICATIONS`, as `allowed` or `denied`, replaces iOS's notifications
with made-up ones, so iOS never asks a UI test for permission.
`HONEYDO_NOTIFICATION_TAP` launches the app as if from a tap on the notification
of the task with that ID.

The test plan sets the server and the notifications for the app that hosts
`HoneydoAppTests` too. A hosted test that lasted about a second had iOS ask for
permission, and the alert kept every later UI test on that Simulator from starting
(2026-12-27).

`HONEYDO_ANIMATIONS=0` turns UIKit's animations off, since XCTest can
[lose count of them](https://github.com/jubishop/groceries/blob/main/docs/ios-app.md#toolchain-notes)
and then wait a minute at each step.

## Screenshots

`bin/screenshots` remakes every picture in `docs/screenshots/`, which the
[README](../README.md) and
[Honeydo's page](https://artisanalsoftware.com/honeydo) on Artisanal Software show.
It takes them from Honeydo Dev in a Simulator that it makes and deletes, with the
`showcase` server and a fixed time, and shrinks them for the web. Run it after
changing a screen that they show, look at each new picture, and commit them. The
website keeps copies of its own, which its
[content page](https://github.com/jubishop/artisanalsoftware.com/blob/main/docs/honeydo-content.md#screenshots)
says how to update.

`ios/HoneydoUITests/ScreenshotTests.swift` takes them, under the
`Screenshots` test plan, so the checks compile it but don't run it. To add a
picture, call `capture` there with its name. The tasks are in HoneydoKit's
`ShowcaseTasks`; keep them made up, with nobody's real name, contact details, or
tasks.

## Run the Dev app

Use a [muted Simulator of your own](ios-app/README.md#simulators-of-your-own)
rather than one another checkout may have booted:

```sh
udid=$(bin/new-simulator honeydo-dev)
xcrun simctl boot "$udid"
open -a Simulator
env -u SDKROOT xcodebuild build -project ios/Honeydo.xcodeproj \
  -scheme Honeydo -configuration Debug \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath ios/build/DerivedData
xcrun simctl install "$udid" \
  ios/build/DerivedData/Build/Products/Debug-iphonesimulator/Honeydo.app
xcrun simctl launch "$udid" com.artisanalsoftware.Honeydo.dev
```

It needs the [local server](development-workflow.md#server) running.
`xcrun simctl launch --console-pty` shows the app's output instead. Run
`xcrun simctl delete "$udid"` when you are done.

## Toolchain notes

Groceries'
[toolchain notes](https://github.com/jubishop/groceries/blob/main/docs/ios-app.md#toolchain-notes)
cover the Xcode and Simulator quirks both apps meet, such as why the commands
above remove `SDKROOT`, the keyboard deadlock, and what the accessibility audits
get wrong.

Honeydo's own tests showed more, in the iOS 27.3 Simulator, the first on
2026-12-26 ([jubishop/honeydo#57](https://github.com/jubishop/honeydo/issues/57)):

- **Audits at every text size:** the clipped-text and Dynamic Type checks lay the
  screen out at each of the 12 text sizes, about 0.15 seconds apiece, and read it
  whether or not it has caught up. So `performHoneydoAudit()` fails only when three
  runs in a row each find an issue, since a real problem is there each time. The
  runs need not find the same issue, and it reports the last run's.
  - On a busy Mac, the Dynamic Type check can call any text's sizes partially
    unsupported.
  - In the first clipped-text run after a launch, the last row on screen can keep
    its old text in the narrower frame of a smaller size, which looks clipped. The
    check leaves that out while less than 70 percent of the text is on screen, so a
    point of scrolling can decide whether a test fails, and it often names no
    element.
  - Near the end of a form, such as at Private in a repeating task's, every run can
    fail a row that shows whole and does scale: the clipped-text check calls it
    clipped, and the Dynamic Type check calls its size unsupported, which `pushedOff`
    doesn't pass over. Audit the form where such a row is out of sight.
  - Which rows are misread depends on where the form has stopped, and stays the same
    from run to run. A test that only scrolls something into view can stop anywhere,
    so `scroll(_:to:)` in `Journeys.swift` drags the form to a set height before an
    audit, well within a range that the checks read right (2026-12-27).
  - A new task's form fails at every height that shows its last switch, "When it's
    done". The form of a task already on the list reads right while Delete Task, the
    row below that switch, is just below the screen, so `AssignTests.swift` audits
    the last switches there. While any of that row shows, the smallest text size moves
    it off the screen, and the check then records it as clipped every time but
    reports it only sometimes, often naming no element (2026-12-27).
  - A repeating task's form has Skip above Delete Task, and reads wrong wherever Skip
    shows, 842 to 868 points down the 874-point screen, now that a Schedule row makes
    it longer. A project's form, which lacks that row, read right in all 4 audits with
    the middle of Skip 842 to 867 points down, which leaves its last row just below
    the screen, so `RepeatTests.swift` audits Skip there. That is on one's own list,
    before the project has a history: with a History row, or on the other person's
    list, a form that read right on one's own didn't (2026-12-29).
  - The checks can also leave the form up to 45 points from where a test scrolled it,
    so a height counts by what three runs from there read. A template's form with both
    dates on reads right with Due Date scrolled to 320 to 365, and one that schedules
    another task with Repeat's choices at 560 to 640 (2026-12-29).
  - A menu that large text replaces with rows makes the checks misread what is below it
    on the screen. With Starts built that way, they called "Add a due time to use this."
    clipped at nearly every height that showed it, though it wraps and shows whole at
    each size. As a plain menu, a form that repeats after it's done reads right with
    Repeat's choices at 340 to 395 and 560 to 640, and wrong at 410 (2026-12-31).
  - With the wheel of "Remind every" open, a new task's form reads right with that row at
    560 to 680, which leaves Private below the screen, and wrong at 480, which shows it
    (2027-01-01).
  - A task's or project's form goes on below the screen, and large text pushes its lower
    rows off that, some of which the Dynamic Type check then calls partially
    unsupported. Which ones can change with how the form is built: once
    [#122](https://github.com/jubishop/honeydo/pull/122) regrouped the rows of
    `TaskFormView`, it named Start Date where it hadn't before, at the same height,
    though that grows at each text size, from 17 to 63 points tall. So
    `performHoneydoFormAudit()` goes by where a row starts, not its name: it passes over
    those whose middle is more than 35 percent of the way down the screen. The highest
    that the check named in the 17 audits of a form was 40 percent down, besides the
    List label, which every audit passes over wherever it is (2026-12-29).
  - An alert's text is called partially unsupported in every run, though iOS lays it
    out itself, so `performHoneydoAudit()` passes over that while an alert shows.
    Audit one that a list's row asks, since large text can move a form's button off
    the screen, which closes the alert it showed. The checks also close a swiped row,
    so a test swipes it again after an audit (2026-12-29).
- **VoiceOver's first start:** in a Simulator that booted lately, VoiceOver waits as it
  starts for the voice service, `axassetsd`, which needs under a second of CPU time
  but runs at background priority. On a busy Mac that took up to nine minutes, during
  which each move fails, and starting VoiceOver again didn't help. So
  `VoiceOverTests.swift` keeps trying its first move for 15 minutes (2026-12-28). It
  also allows each test 45, which counts only in a run that turns XCTest's time limits
  on, as neither the test plan nor `bin/check-ios` does.
- **Double taps for VoiceOver:** a Simulator can lose most of them for over three
  minutes on end. When VoiceOver is slow to answer a touch, the app gets the double
  tap's first tap as a raw touch too. A button then dims but passes over VoiceOver's
  press, and iOS cancels the raw touch (2026-12-28).
  - **Cause:** in Simulators that otherwise lost none, pausing VoiceOver's process,
    `vot`, for 100 to 400 ms at a time lost 16 of 18, and letting it run only in
    macOS's background band lost 5 of 7. Pausing `backboardd`, which routes touches,
    lost none of 35. What slows VoiceOver in a check wasn't found.
  - **What ends it:** VoiceOver answering in time again, after which the next double
    tap or two land. Runs of up to 14 losses over a minute ended by themselves, and
    the longest seen, 17 over three minutes, ended with its test. Moving VoiceOver,
    starting it again, or waiting 3 seconds before a double tap didn't end one.
  - **What doesn't avoid it:** `tap(withNumberOfTaps:)` is lost the same way.
    VoiceOver's keyboard command for a press, Control-Option-Space, does nothing in
    the Simulator, though Control-Option-Right Arrow does move VoiceOver.
  - **It can press twice:** the raw touch can press too, and then VoiceOver's press
    lands on whatever that opened: in a task's form on its history, and in a project on
    the button for its form. With VoiceOver paused for 65 ms of every 105, this failed 1
    of 3 runs of the checklist's test and 4 of 9 of the project's, until each test
    closed what the second press opened.
  - **Swipes go wrong too:** with VoiceOver paused for 85 ms of every 125, it could take
    a swipe up, which says a row's next action, for a finger to follow, and move to
    another row. That failed 5 of 6 runs of the checklist's test, until the tests went
    back to the row and swiped again.
  - **What the tests do:** `doubleTap(until:_:is:)` in `VoiceOverTests.swift`
    repeats one that changed nothing after 5 seconds, for 6 minutes. Where a second
    press can open something else, the test's `recover` closure closes that. If nothing
    lands, or something still covers what it taps, the test fails with "VoiceOver failed
    to double tap". From
    [jubishop/project-starter#304](https://github.com/jubishop/project-starter/issues/304)
    on, `bin/check-ios` runs a test that fails in those words once more, on another
    Simulator. `expectActions(_:of:in:)` hears a row's actions again for as long.
  - In about one launch of ten, repeating one on a text field doesn't help until
    VoiceOver starts again, so `testEditsANoteThatOffersItsLinks` starts it again
    (2026-12-27).
