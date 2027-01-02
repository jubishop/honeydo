---
status: current
---

# Sync design

This page defines how Honeydo's two people keep their lists in step through the
server: a task's fields, what each edit writes, what each phone receives, how
concurrent edits settle, and how the server schedules and sends notifications.
It ends with
[what the shared sync code must let an app define](#what-the-shared-code-must-let-an-app-define).

It records only what differs from Groceries'
[sync design](https://github.com/jubishop/groceries/blob/main/docs/sync-design.md),
which describes the clocks, the merge, the change feed, requests, photos, and
the phone's sync engine that the two apps
[share](architecture.md#shared-sync-code--2026-12-25) in the
[`app-sync` bundle](app-sync/README.md). Whatever this page leaves out works as
it does there. The [shared package](development-workflow.md#shared-package), the
[server](development-workflow.md#server), and the [app](ios-app.md) do all of it.

The agent made every decision here on 2026-12-25, for
[jubishop/honeydo#2](https://github.com/jubishop/honeydo/issues/2), and
corrected some on 2026-12-26, for
[jubishop/honeydo#19](https://github.com/jubishop/honeydo/issues/19),
[jubishop/honeydo#7](https://github.com/jubishop/honeydo/issues/7),
[jubishop/honeydo#26](https://github.com/jubishop/honeydo/issues/26),
[jubishop/honeydo#53](https://github.com/jubishop/honeydo/issues/53), and
[jubishop/honeydo#55](https://github.com/jubishop/honeydo/issues/55), and added
[start dates](product-brief.md#start-dates-and-upcoming--2026-12-26) and
[repeating tasks](#repeating-tasks--2026-12-26) the same day, for
[jubishop/honeydo#42](https://github.com/jubishop/honeydo/issues/42) and
[jubishop/honeydo#43](https://github.com/jubishop/honeydo/issues/43), and what
follows from
[either person changing any task](product-brief.md#either-person-can-change-any-task--2026-12-26),
for [jubishop/honeydo#48](https://github.com/jubishop/honeydo/issues/48), and from
[keeping deleted ones](#deleted-tasks--2026-12-26), for
[jubishop/honeydo#49](https://github.com/jubishop/honeydo/issues/49), and
[checklists](#checklists--2026-12-26), for
[jubishop/honeydo#47](https://github.com/jubishop/honeydo/issues/47). It added
[projects](#projects--2026-12-28) on 2026-12-28, for
[jubishop/honeydo#77](https://github.com/jubishop/honeydo/issues/77), and
[a private mark for each person](#whose-mark-hides-a-task--2026-12-28), for
[jubishop/honeydo#93](https://github.com/jubishop/honeydo/issues/93), and
[templates and entries](#templates-and-entries--2026-12-29) on 2026-12-29, for
[jubishop/honeydo#105](https://github.com/jubishop/honeydo/issues/105), and
[permanently deleting a task](#permanently-deleting-a-task--2026-12-30) on 2026-12-30, for
[jubishop/honeydo#124](https://github.com/jubishop/honeydo/issues/124), and
[Someday](#someday--2026-12-31) on 2026-12-31, for
[jubishop/honeydo#155](https://github.com/jubishop/honeydo/issues/155), and
[reminders until a task is done](#reminders-until-a-task-is-done--2027-01-01) on
2027-01-01, for
[jubishop/honeydo#163](https://github.com/jubishop/honeydo/issues/163). They
rest on the owner's in the [product brief](product-brief.md) and the
[architecture](architecture.md).

## People and phones — 2026-12-25

**Decision (agent):** The shared package names exactly two people by fixed
random IDs. Each install of the app makes an ID of its own, which stamps its
clocks and names its push token, apart from who uses it. The bundle and
Groceries, which have the same split, call that the phone ID.

- **Names** come from the server's environment, as `HONEYDO_OWNER_NAME` and
  `HONEYDO_SECOND_PERSON_NAME`, and it won't start without both. The app asks
  for them at each launch and keeps the last answer, so only the first launch
  needs a connection.
- **After a reinstall,** or a first install on another phone, the same person
  has a new install ID and pulls everything they may see from the beginning.
- **A phone set up from another's backup** starts with a copy of its database,
  so the app makes a new install ID there and
  [keeps everything else](app-sync/README.md#a-phone-set-up-from-anothers-backup).
- **Changing who uses a phone,** in Settings, corrects a wrong pick. It needs a
  connection. The phone syncs first, and refuses the change unless that succeeds
  and leaves nothing to send: no edit, no photo, and none of the
  [full push](https://github.com/jubishop/groceries/blob/main/docs/sync-design.md#reconciling)
  that follows a restore. It then has the server drop its push token, and clears
  its delivered notifications. In one transaction it deletes every task and
  photo it holds and its feed cursor, and becomes the other person's, keeping
  its install ID and latest clock. Then it registers its token again and pulls
  from the beginning. After that sync it clears its delivered notifications once
  more, since a push already sent can still arrive. An edit made during the
  change stops it, and the phone then only registers its token again.

**Why:** Two installs that shared a clock ID could each keep a different write
for good. A phone that changes hands must not go on holding, showing, or being
notified of the first person's private tasks, whose titles its delivered
notifications hold. After a restore, it may also have the only copy of tasks
that the server lost.

**Rejected:** changing people while offline or with edits waiting, which would
leave one person's private edits to be sent as the other.

## Tasks — 2026-12-25

**Decision (agent):** `task` is a record type, whose ID is random, but for
[an entry that a template makes](#templates-and-entries--2026-12-29). The template
is the only other type.

| Field | Value | Absent means |
| --- | --- | --- |
| `title` | Text | The phone doesn't have the task yet, so the app doesn't show it |
| `note` | Text | No note |
| `list` | The person whose list it is on | Not known yet, so no phone is sent it |
| `assignedBy` | The person who assigned it, or the one whose list it is on once they moved it there | Nobody: it is its person's own |
| `private` | Boolean: the last mark that either person made | Visible to both |
| `hiddenByOwner`, `hiddenBySecond` | Boolean: [that person's own mark](#whose-mark-hides-a-task--2026-12-28) | They made none |
| `position` | Its [place in the list](#order-of-a-list--2026-12-25) | Below every task that has one |
| `start` | A date or a time, as [Dates and times](#dates-and-times--2026-12-25) says, or `null` | No start date |
| `due` | The same, or `null` | No due date |
| `someday` | Boolean: whether someone put it into [Someday](#someday--2026-12-31) | It is on its list, or waits for its start |
| `repeats` | Its [rule](#repeating-tasks--2026-12-26), its [pick](#templates-and-entries--2026-12-29) of another task, or `null` | It doesn't repeat, and schedules nothing |
| `movedFrom` | The date its schedule gave the turn it is on, once someone moved that, or `null` | The turn wasn't moved |
| `usual` | The `start`, `due`, and `notifyAt` that later turns go on from, when they aren't that turn's own, or `null` | They are its own |
| `history` | When it was done, and what putting it back takes | Never done as a repeating task |
| `itemHistory` | [What was checked off](#what-was-checked-off--2026-12-27) in each past turn | None that had a checklist |
| `photo` | A photo address or `null` | No photo |
| `checklist` | Its [items](#checklists--2026-12-26), or on a project, which has none, the [tasks that were permanently deleted](#permanently-deleting-a-task--2026-12-30) from it, as items that were removed | No checklist |
| `completedAt` | When it was completed, or `null` | Open |
| `completedBy` | The person who completed it, or did a repeating task the last time | Not known |
| `notifyWhenStarts` | Boolean | Off |
| `notifyWhenDue` | Boolean | Off |
| `notifyAt` | The time chosen for "First", or `null` | Off |
| `remindEvery` | How often to [remind again](#reminders-until-a-task-is-done--2027-01-01) until it is done, or `null` | Each reminder comes once |
| `notifyNow` | Boolean, for "Right now" | Off |
| `notifyWhenDone` | Boolean | Off |
| `snoozedUntil` | When a snoozed notification repeats, or `null` | Not snoozed |
| `deleted` | Boolean | Not deleted |
| `deletedBy` | The person who deleted it | Not known |
| `isProject` | Boolean | It is a task, not a [project](#projects--2026-12-28) |
| `project` | The ID of the project it is in, or `null` | In none |
| `turnChecks` | What was checked off of it in the [last turns](#projects--2026-12-28) of its project | Nothing known |
| `deletedTasks` | On a project, the IDs of the tasks that were deleted along with it | None were |
| `template` | The ID of the [template](#templates-and-entries--2026-12-29) that made it, or `null` once it has none | Nobody's entry but its own |
| `timesPutBack` | How often it was put back, on a task that had a pick | Never |
| `scheduled` | What `timesPutBack` was when its pick last made an entry | It has made none |
| `skipped` | Boolean, beside `deleted` | Not skipped |
| `takenBack` | Boolean, beside `deleted`: putting another entry back took this one with it | It wasn't |

Times are in milliseconds since the Unix epoch.

- **A task is its person's own** when `assignedBy` is empty or names them. Moving a
  task to one's own list names oneself there, since builds from before that can't
  read a `null`.
- **A task is private** only while it is its person's own and
  [their mark](#whose-mark-hides-a-task--2026-12-28) hides it. So an assigned task
  isn't, and neither person can make one so.
- **`completedBy` counts** only while it has the same clock as `completedAt`, or as
  `history` on a repeating task that isn't completed. A build from before it writes
  those alone, which leaves the task's last completion to nobody.
- **`deletedBy` counts** in the same way, only while it has the same clock as
  `deleted`, and so does `takenBack`. `skipped`
  [counts for longer](#templates-and-entries--2026-12-29), and `deletedBy` with it.

### Whose mark hides a task — 2026-12-28

**Decision (agent):** Each person has a mark of their own on a task, and only the
mark of the person whose list it is on counts, unless the other assigned it to them.
So whatever phones do apart, a task that its person hid last stays hidden, and a mark
that the other person made while it was still on their list neither hides it nor shows
it.

- **Whatever writes `private`** for a task on one's own list writes the same to one's
  own mark, in the same edit. Assigning writes only `private: false`.
- **`private` alone** comes from a build from before the marks. When neither mark has
  its clock, it is the mark of whomever `assignedBy` names on that clock, or else of
  the task's person, if `list` has that clock or nobody ever wrote `assignedBy`.
  Otherwise nothing tells whose it is, and the task's person's own mark counts.
- **The other person's name in `assignedBy`** says that they assigned the task when it
  has the clock of `list`. An older or later one does too, until the task's person
  makes a mark at or after the time on that clock. So a task stays assigned when it
  leaves a project for the same person's list, which writes `list` alone. But it is
  its person's own once they put it into a hidden project, or took it while the other
  person hid it, not having heard. A build from before the marks wrote `private` with
  `list` in place of that mark.
- **Older builds** go on reading a task as hidden, since hiding one still writes
  `private`, and the `assignedBy` that they look for beside it. When two phones
  changed a task apart, such a build can tell the task's own person that it is visible
  though it is hidden. And when such a build hides a task without having heard of a
  move, that still doesn't count.
- **Stored tasks** without marks are seen by whoever saw them before, so the feeds
  needed no migration.

**Why:** `private` alone didn't say whose mark it was. One phone's hiding stopped
counting once it met a name in `assignedBy` that the same person's other phone had
written, and the task showed to the other person.

**Rejected:**

- **One field that names whose mark `private` is.** When one person takes a task and
  hides it while the other hides it on the first list, the later mark would replace
  the other, and show the task to the person it was hidden from.
- **`assignedBy` with every hiding,** which would say that someone assigned a task that
  the other person was taking meanwhile.
- **`list` with every hiding,** which would take back a task that the other person had
  moved to their list.

### What each action writes

The app alone sets the brief's
[one limit](product-brief.md#either-person-can-change-any-task--2026-12-26), on
private tasks. The server takes any valid edit from either phone. Each action
stamps all its fields with one clock, so fields that change together stay together
through a merge. The table leaves out one's own
[mark](#whose-mark-hides-a-task--2026-12-28), which goes with `private`.

| Action | Writes |
| --- | --- |
| Add to one's own list | `title`, `list`, a `position` on top, and whatever else was set |
| Assign, whether a new task or an open one on one's own list | `list`: the other person; `assignedBy`: oneself; `private: false`; a `position` on top; every switch, `notifyAt`, and `remindEvery` as the form shows them; `snoozedUntil: null`; for a new task, what adding writes too |
| Assign back | The same as assigning. The form starts with every switch off |
| Move to one's own list | The same as assigning, with oneself in both `list` and `assignedBy`, `notifyNow` and `notifyWhenDone` off, and `private` as the form shows it |
| Edit | The fields that changed. Giving a task without a due time one also writes `notifyWhenDue`, which the form then turns on. Giving one without a start time one writes `notifyWhenStarts` too, which starts off. A new `start`, `due`, or `notifyAt` also writes `snoozedUntil: null`. Turning "Until it's done" on or off writes `remindEvery`, and `notifyAt` if "First" comes or goes with it. Turning it off also takes "First" out of a `usual` that has it. A new `start` writes a `position` on top if the task was waiting to start or now will be. A new date for a scheduled turn also writes [`movedFrom` and `usual`](#repeating-tasks--2026-12-26), and a new `start` or `notifyAt` writes `usual` when the turn has one. An edit that writes the dates of a turn that [took over from a missed one](#checklists--2026-12-26) also unchecks the items as of then. That one, and one that changes the checklist, first writes [what was checked off](#what-was-checked-off--2026-12-27) for the missed ones |
| Put into Someday | `someday: true`; a `position` on top of Someday; and `null` for each date, `repeats`, `remindEvery`, and `snoozedUntil` that it had or that a template gave it, even as `null`, each with a [clock of its own](#someday--2026-12-31) |
| Take out of Someday | `someday: false`; a `position` on top of the list; and the dates that the form gave it |
| Check off an item, or uncheck it | `done` of that item in `checklist`, and what was checked off for missed turns, as an edit does |
| Save a changed checklist, in adding or editing a task | In `checklist`, each new item's `text` and `position`, with `done: true` if it is checked; each reworded item's `text`; each moved item's `position`; and the removal of each one taken out |
| Make private, or visible again | `private`, and `assignedBy`: oneself, if one moved it to one's own list |
| Complete | `completedAt`: now; `completedBy`: oneself |
| Put back | `completedAt: null`. The task returns to its old place |
| Check off a repeating task | The next turn's `start`, `due`, and `notifyAt`, of those that it or this turn has; `history` with the time added; `itemHistory` with its items added, if it has a checklist; `completedBy`: oneself; `completedAt: null`; `snoozedUntil: null`; `done: false` for every item of `checklist`; a `position` on top if the next start is ahead |
| Put a repeating task back | `history` without its last time, and `itemHistory` without that one's items; the `start`, `due`, `notifyAt`, `movedFrom`, and `usual` from before that, and the `position` if checking it off moved it; `completedBy`: whoever did it the time before, if known; `snoozedUntil: null`; `done` for every item of `checklist`, as it was before that, if known, unless [another turn has taken over](#checklists--2026-12-26) since |
| Skip a turn of it | What checking it off writes, but `history`, `completedBy`, and in `itemHistory`, that turn |
| Delete | `deleted: true`; `deletedBy`: oneself; and on a project's entry that it was in and that nobody changed yet, `timesPutBack: 0`, as moving it out writes |
| Put a deleted task back | `deleted: false`. The task returns to its old place |
| Permanently delete a deleted task | Nothing on it: its record [goes](#permanently-deleting-a-task--2026-12-30). On its project, its removal from `checklist`, and `itemHistory` without it |
| Add to a project, or put into one | `project`; a `position` at its end; `private` as the project has it, if either is private, as making it private writes it; `list` too, if the project is private; for a task that was on the other list, what moving it writes too; and `null` for each date, `repeats`, `remindEvery`, and `snoozedUntil` that it had |
| Take out of a project onto a list | `project: null`; `list`, a `position` on top, and `private` and `assignedBy`, as moving it writes them; its dates as the form shows them; and on a project's entry that nobody changed yet, `timesPutBack: 0`, as when it goes into another project |
| Move, hide, or show a project | What a task writes, and on every task in it, the same `private`, and if it moved, `list` and `assignedBy`, with `notifyNow` and `notifyWhenDone` off |
| Check off a repeating project, put it back, or skip a turn of it | What a repeating task writes, and on every task in it, `completedAt`, `done` for every item, and `turnChecks`, as [its turns](#projects--2026-12-28) say |
| Delete a project | What a task writes, and `deletedTasks` |
| Pick another task to schedule | `repeats`, and the [template](#templates-and-entries--2026-12-29) of the picked task, unless one lasts already |
| Check off a task with a pick | What completing it writes; `scheduled`; and the new entry |
| Skip a task with a pick | What deleting it writes; `skipped: true`; `scheduled`; and the new entry |
| Put a task with a pick back | `completedAt: null`; `deleted: false` if it was skipped too; `timesPutBack`; and on the entry it made, unless someone changed that, `deleted: true` and `takenBack: true` |
| Delete a completed entry | What deleting a task writes, on every completed entry of the same task |
| Hide or show a task linked to others by picks | `private` as hiding writes it, on each of them, and `template: null` on an entry that stays visible while its template is hidden |
| Drag | `position`, or that of every task in order with it if there is [no room](#order-of-a-list--2026-12-25) |
| Snooze | `snoozedUntil` |

## Order of a list — 2026-12-25

**Decision (agent):** Each task carries its own `position`, a string of decimal
digits that never ends in 0. Lists show the greatest first, compared as text,
which orders them as decimal fractions. Ties go by task ID.

- **On top:** a new, moved, or dragged task that goes on top takes the 13
  digits of the action's clock time, or of the top task's time plus a
  millisecond if that is later, then six random digits.
- **Until a task starts,** its key holds the start's time in place of the
  action's, so once it starts, it is on top. A date's time is midnight where the
  phone that writes it is. The top task is the top one on the list, never one that
  waits, so what is added meanwhile stays below.
- **Between two tasks,** or below the last, a drag takes a random key from the
  middle half of the gap, with enough digits to leave a million choices there.
- **With no room** between the two, since they share a key or one between them would
  pass 100 digits, the drag instead gives every open task on the list a new key on
  top, all from that action's time, in the order shown.
- **Someday** is in order by itself: a task goes on top of those there, and a drag goes
  between two of them (2026-12-31).

**Why:** An action writes only the tasks it moves, so a drag here and a new task
there both merge. Keys that start with the time also settle where they land: two
actions on top end up as if they had happened in turn, whichever phone syncs first.

**Rejected:** one record holding the list's order, where the later of two edits
would undo the other, and keys without a time, which would leave it to chance which
of two tasks that went on top on two phones ends up higher.

## Someday — 2026-12-31

**Decision (agent):** A task is in [Someday](product-brief.md#someday--2026-12-31)
while all of this holds, which every phone works out from the task's record alone, as
`isSomeday` in the shared package:

- **`someday` is true.**
- **It has no date:** `start`, `due`, `repeats`, `notifyAt`, and `snoozedUntil` are all
  `null` or absent.
- **It is in no project.**
- **Nothing took it out since:** none of `start`, `due`, `repeats`, `notifyAt`, and
  `project` has a later clock than `someday`, even if it holds `null`. A `notifyAt` no
  later than `notifyNow` doesn't count, since assigning a task writes both.

`remindEvery` goes along with the dates, and is `null` there too. But it is none of them:
written alone, it has nothing to begin from, and so doesn't take a task out (2027-01-01).

So a date wins. If one phone puts a task into Someday while the other gives it a date,
a repeat, or a timed notification, or snoozes one, the task is on the list or in
Upcoming with that, and stays out once that goes.

- **The older date too:** each `null` that goes with `someday` has a clock only just
  later than what it replaces, not the action's own. It loses to any date that the other
  person set since, even before the action, which this phone hadn't heard of. A date
  that came while the form was open stays too. The dates that a template
  [makes an entry with](#templates-and-entries--2026-12-29) are nobody's, so a phone that
  makes the same entry later doesn't bring them back, nor one that the template got since.
- **Coming out** some other way, as with a date or into a project, leaves `someday`
  true. The next edit in the form writes `false`, just later too, since assigning the
  task could otherwise send it back once its other time goes.
- **Assigning one** that stays there leaves its `notifyAt` as it is, so a date that this
  phone hadn't heard of wins.
- **Its `position`** is among the others in Someday, which are in order as
  [a list](#order-of-a-list--2026-12-25) is.
- **The server** reminds nobody of it and leaves it out of the badge for its lack of
  dates, and needs to know only the field. It gets that before any phone does, since it
  refuses a write with one that it doesn't know.
- **An older build** doesn't know `someday`, and shows the task on the list. The dates it
  gives the task win as any do.

**Rejected:** a special value of `start`, which an older build couldn't read, and which
one phone's due date would leave in place.

## Repeating tasks — 2026-12-26

**Decision (agent):** One record holds every turn of a repeating task. The
[brief](product-brief.md#repeating-tasks--2026-12-26) says which date comes next,
and `RepeatRule` in the shared package works it out, for the app and the server.

**The rule** is one field, so two edits can't merge into half of each:

```json
{
  "from": "schedule",
  "every": 1,
  "unit": "week",
  "days": [3, 6],
  "missed": "keep",
  "zone": "America/Los_Angeles"
}
```

- **`from`** is `schedule`, or `done` for "After it's done", which has no `days`
  or `missed`.
- **`unit`** is `day`, `week`, `month`, or `year`.
- **`days`** are weekdays from 1 for Sunday, days of the month with 32 for the
  last day, or dates of the year such as `"04-15"`. A schedule of days has none.
- **`missed`** is `keep`, `move`, or `every`.
- **`zone`** is the time zone of the phone that set the rule. A phone or server
  that doesn't know it uses UTC.

The server rejects a malformed rule. A phone shows a task whose rule it can't read
as an ordinary one.

**The history** holds the times the task was done, and what the task had before
each of the last ten, with who had done it the time before, if known, and the IDs
of the checked items if it had a [checklist](#checklists--2026-12-26):

```json
{
  "done": [1798000000000, 1798604800000],
  "undo": [
    {"due": "2026-12-22"},
    {
      "due": "2026-12-28",
      "movedFrom": "2026-12-29",
      "usual": {"start": null, "due": "2026-12-29", "notifyAt": null},
      "completedBy": "0873F8F2-9202-4FCF-BA24-F47D6801F3B3",
      "checked": ["5B0C8A57-6A8E-4C0B-9C55-1B8B7F2F7C11"]
    }
  ]
}
```

Ten years of daily times take about 50 KB, well within the 1 MiB push limit. It is
on the task's own record, since a [feed](#what-each-phone-receives--2026-12-25)
decides who may see a record from that record alone.

- **A moved turn** keeps the date it was moved from in `movedFrom`, and in `usual`
  the dates it would have if nobody had moved it, from which the phones and the
  server work out the next one. Both count only while no write to the task's date,
  `due` or else `start`, is later than their own. So each new date writes them
  again, and checking off, or an older build's edit, leaves them behind.
- **`usual`** holds all three dates, with `null` for none. An edit that changes the
  day leaves them as they were, whatever else it changes. One that doesn't works
  each date it changed into them, as the
  [brief](product-brief.md#repeating-tasks--2026-12-26) says. A `start` or
  `notifyAt` written later than `usual`, as by a phone that hadn't heard of the
  move, counts for later turns in place of the one there.
- **A turn moved by a build before `usual`** has only `movedFrom`. Later turns then
  have the start, due time, and reminder that it has itself.
- **A turn that is skipped** goes on to the one that would come if it had been done
  that day, or on its own day if that is still ahead, as the
  [brief](product-brief.md#skip-and-delete--2026-12-28) says. Only its dates tell the
  server and other phones, so builds from before Skip need nothing (2026-12-28).
- **Turns that nobody did** write nothing. Each phone and the server works out from
  the dates last written, the rule, and the time which turn a task that moves is
  on, and how many are to do. An edit to such a task's dates, rule, or list
  writes all the dates of the turn it shows.
- **A `completedAt` on a repeating task** comes from an older build, or from Done
  on a phone that hasn't pulled the task yet. The next updated phone of its person
  that holds the whole task checks it off as of that time. It keeps the
  `completedBy` that came with it, or else names nobody.

**Rejected:** writing each missed turn as it passes, since two phones and the
server would each write it, and a private task's phone may be off for weeks.

## Templates and entries — 2026-12-29

**Decision (agent):** A task whose check-off schedules
[another one](product-brief.md#a-task-that-schedules-another--2026-12-28) has a
**pick** in `repeats` in place of a rule. It names a `template`, a second record
type, from which each check-off makes a new `task`. "This task" and schedules go on
keeping every turn on [one record](#repeating-tasks--2026-12-26).

**The pick** says which template, and how long after the check-off:

```json
{
  "from": "another",
  "template": "2F1C3A64-9B0E-8D52-A7C1-6E0B4D5F9A38",
  "every": 3,
  "unit": "day",
  "zone": "America/Los_Angeles"
}
```

- **A build from before templates** can't read this rule, so it shows the task as an
  ordinary one, and completes it as one. A server from before them refuses it.
- **In a project,** a task has no pick, as it has no dates.

**A template** has the fields of a task that say what it is, whose it is, and who may
see it: `title`, `note`, `photo`, `checklist`, `isProject`, `project`, `position`,
`list`, `assignedBy`, the three marks, `repeats` with a pick or `null`, the switches
other than `notifyNow`, `remindEvery`, and `deleted` and `deletedBy` for a project's tasks.

- **Its dates** count from the day that the wait ends. `start`, `due`, and `notifyAt`
  are each `null` or an object such as `{"days": 2, "minute": 1020}`, for 5:00 PM two
  days after that day. Without `minute`, it is a date. With no `start`, `due` is on
  that day. A task with neither gives it a `start` on that day, and its `notifyAt`, if
  any, is then too. They are worked out in the pick's zone.
- **A type of its own** keeps it off a list on builds from before it, which skip a type
  they don't know, and keeps the server from scheduling anything for it.
- **A project's template** has a `template` for each task in it, whose `project` names
  it, as a project's tasks name that. Each has the project's `list` and marks but its
  task's own `assignedBy`, and so does each task of an entry. Builds up to 1.0.1 (15)
  wrote the project's there, and what they made stays as it is.

**IDs** follow from what each is made from, so two phones apart make one of each:

- **A template's** comes from the task it was made from: from its ID, or once its
  `template` was set to `null`, from its ID and the clock of that.
- **An entry's** comes from the entry that was checked off or skipped, and its
  `timesPutBack`. The tasks in a project's entry or template have IDs from its own and
  from those of the tasks they are copies of.

**The entries of one task** are those whose `template` names its template, and the task
that this was made from, whose `template` nobody ever wrote. A task in a project is
none. Completed and [History](product-brief.md#a-task-that-schedules-another--2026-12-28)
go by them. Which was made last is told by the clock of `template`. One that goes into a
project gets `template: null`, so taken out again, it is a task of its own.

**What is made comes before what people do.** A new entry's fields, and those of a
template that the phone knows of no other version of, have clocks of time 0, below
every person's edit, with the time of the check-off or pick as their counter. So:

- **An entry checked off on two phones** apart makes one entry, as the later check-off
  makes it. What someone changed of that entry meanwhile stays.
- **A template that ended and is made anew** has ordinary clocks, to replace what it
  held. A checklist item that was removed from it comes back under another ID, which
  follows from the first. So does a project's task that the template lacks, since it may
  have had one that was [erased](#permanently-deleting-a-task--2026-12-30).
- **"Changed since"** means that a field has a later clock than that, other than
  `position`, `template`, and those that say who may see it. A project's entry has also
  changed once a task that it was made with has, or was deleted. One that was moved out
  names the project no more, but its ID, which follows from the entry's and the
  template's task's, still tells that it came from there. Since a phone can lack that
  task or the template, and nothing is left of a deleted task in the end, moving one out
  or deleting it also has the entry count as changed by itself, by a `timesPutBack` of 0
  with a clock of time 1.
- **The server** takes the counter for the time that such a field was written, so an entry
  reminds nobody of a time from before the check-off.

**Whether a template lasts** is worked out from the records and written nowhere. It does
while some entry that is neither completed nor deleted leads to it by picks, directly
or through other templates. A pick counts only between two that are both private or both
visible.

**An entry that is gone** has `deleted`, but:

- **One that was skipped stays so** until someone puts it back or deletes it, which writes
  `timesPutBack` or `deletedBy` with a later clock. Whatever else wrote `deleted` since
  came from a phone that hadn't heard of the skip, as it took the entry away, or brought it
  [back](#what-an-erased-entry-had-scheduled--2026-12-30). Builds up to 1.0.1 (17) write the
  same fields, but take such an entry for one that is there again until they are updated. A
  later `timesPutBack` doesn't count while `deleted` is still from the skip: it is from
  someone who undid a check-off without having heard of the skip, or from such a build, as it
  made the entry that the skip lacked.
- **One that was skipped and also completed** counts as completed, so skipping it on one
  phone and checking it off on another is a check-off. Both make the same new entry.
- **One that was taken back** counts as there again once it was changed since, as by the
  other person, whose phone hadn't heard. Otherwise Recently Deleted leaves it out.
- **The next phone to hear of either** writes `deleted: false`, since an older build, and
  what fetches photos, go by that alone. It does so for a project too when only a task in
  it was changed, of which the project's own record doesn't tell.

**A check-off without the rest** comes from an older build, or from a notification's Done
on a phone without the template. A check-off or a skip is also left without it when
another phone had put the entry back before, which took away the one that both had made.
The next updated phone of the task's person that holds the template makes the entry, as of
the time of the check-off or skip, when `scheduled` isn't its `timesPutBack` and the pick
is no later.

**When two phones each put an entry back,** both raise `timesPutBack` to the same number,
whose entry one of them may have made by checking it off again in between. The next
check-off or skip takes that one for its own while it is still to do and names the same
template, and otherwise raises the count to the first with no entry like that. One that was
made, which `scheduled` tells, and that the phone lacks was
[erased](#permanently-deleting-a-task--2026-12-30), so the count passes it too. Making what
a check-off was left without passes over only those that were taken back, since any other
can be what the same check-off made on another phone. For a skip, that count is only just
later than the one it replaces, so it doesn't count as putting the entry back.

**What is linked by picks** is private or visible as a whole. A record says who may see it
by itself, so hiding one writes the marks of each other one, completed and deleted ones
included, and of the tasks that a project has, that went with it, or that can still be
put back into it.

- **An entry that stays visible** while its template is hidden, since no pick links the
  two, gets `template: null`, before anything else is written. It is a task of its own
  from then on, and a later pick of it makes a template with another ID, which tells
  nothing of the first.
- **When two phones' edits leave them apart,** as when one checks off an entry while
  another hides it, the next phone that holds both settles it. A visible one that was
  marked before the other was hidden is hidden too. One that can't be, since it is on
  the other person's list, or they assigned it or a task that a project has or that went
  with it, loses its pick instead. So does a deleted one like that when someone hides the
  rest, which it doesn't keep from being hidden. That write is only just later than the
  pick, so that an entry that was taken back doesn't count as changed. Each settling
  write, too, is only just later than what it replaces, as for a
  [project's copies](#projects--2026-12-28), and never shows anyone more.
- **What one without its pick had made** stays when someone puts that one back, since
  doing it again no longer makes another. So whichever phone takes the pick also has the
  entry count as changed, by a `timesPutBack` of 0 with a clock of time 1. It does so for
  one that someone deleted too, since they can still put that back. When a phone that
  hasn't heard of this puts the first one back, the entry is gone only until the two edits
  meet.

**Accepted:** when someone skips or deletes an entry that they had changed, and the other
person, who hasn't heard, later puts back the one before it:

- **One that they deleted** is there again, since nothing tells whether they had put it back
  by then. Someone can delete it again.
- **A task that they had added to a project** before they skipped that shows on its list by
  itself, as one [left over](#permanently-deleting-a-task--2026-12-30) does, since
  `deletedTasks` is from the other phone, which didn't know of it. It is in the project
  again once someone puts that back.

**Rejected:**

- **A mark on a `task`** that makes it a template. A build from before it would show it
  as a task to do, and the server and every query for tasks would have to leave it out.
- **The pick beside a `done` rule,** which a build from before it would read as "This
  task" and repeat the task by itself.
- **A list of its entries on the template,** where two phones' check-offs would have to
  agree on one record.
- **Writing when a template ends,** which putting an entry back would have to undo, and
  which another phone's edit could make wrong.

## Checklists — 2026-12-26

**Decision (agent):** A task's `checklist` is a
[field of items](app-sync/README.md#items), which merges each field of each item by
itself. An item's ID is random, and its fields are:

| Field | Value | Absent means |
| --- | --- | --- |
| `text` | Text of 1 to 200 characters | The phone doesn't have the item yet, so the app doesn't show it |
| `done` | Boolean | Not checked |
| `position` | Its place, a string of digits like a [task's](#order-of-a-list--2026-12-25) | Above every item that has one |

- **The least position comes first,** unlike a list's. So items that go at the end
  take keys that begin with the action's time, and two people's settle as if they
  had been added in turn.
- **Between two items,** new or moved ones take keys in that gap. Saving gives keys
  only to those, unless one would pass 100 digits, when all get new ones.
- **The form saves** what changed since it opened, against the items that the phone
  holds by then. An item the other person added stays, and one they removed stays
  gone.
- **The app adds up to 100 items, and the server takes 200,** so two phones that
  each add items offline never pass that. The server refuses a push that does.
- **A removal is for good** and wins over any other write to its item.
- **For the next turn,** checking off a repeating task writes `done: false` for
  every item, those already unchecked included. So a check that the other phone
  made earlier, and sends later, doesn't stay for the next turn.
- **When a missed turn moves,** nothing is written. While the task is on a later
  turn than its dates were last written for, a check counts only if the clock of
  its `done` is no earlier than when that turn took over, which the phones work out
  as they do the turn.
- **An edit that writes that turn's dates** would make the older checks count
  again, so it also writes `done: false` for every item, on a clock of the moment
  that the turn took over. That undoes every older check, one that the other phone
  sends later included, and no check made since. An item that the phone hasn't
  heard of by then keeps its check, as when checking off the task.
- **Putting back a turn that has made way since** restores none of its checks. It
  unchecks every item as of when the turn that took over did, and writes
  `done: true` again for those checked for that one, some of which can be from
  before.
- **A build from before checklists** syncs, and leaves them alone. An updated phone
  gets those of the tasks it already held. When such a build checks off a
  repeating task, its items stay as they are, and the checks kept for earlier
  turns are lost, so putting one of those back leaves the items' checks alone.

**Rejected:** a record for each item. A
[feed](#what-each-phone-receives--2026-12-25) decides who may see a record from
that record alone, which wouldn't tell that its task is private.

## What was checked off — 2026-12-27

**Decision (agent):** A task's `itemHistory` holds what was checked off in each past
turn that had a [checklist](#checklists--2026-12-26). Each text, and each list of
them, is there once:

```json
{
  "texts": ["Vitamins", "Stretch", "Floss", "Water the plants"],
  "lists": [[0, 1, 2, 3]],
  "turns": [["2026-12-25", 0, "3"], [1798434720000, 0, "7"]]
}
```

- **A turn** has the time it was done, as in `history`, or for one that made way
  for the next with something checked, the day of its date. Then come its list and
  which of those items were checked, four to a hexadecimal digit, the first in the
  digit's lowest bit. So "7" is the first three.
- **Ten years** of a daily routine with 20 items take about 100 KB, well within the
  1 MiB push limit.
- **A turn that made way** wrote nothing, so each phone works out its entry from the
  checks, by when each was made and which turn the task was on then. The first edit
  that would lose those checks, or change the items, writes the entry with it.
- **A check that reaches the phone after that** still counts for the entry, by its
  item's text, unless the item was reworded, removed, or checked again meanwhile. It
  is in no entry when the entry's items lack its own, such as one the other person
  just added, or once someone checks off the task or edits its dates, which unchecks
  every item.
- **That write is on the clock of the `itemHistory` it adds to,** with its counter
  higher by 1,000 for each check added. Both phones may write it, and the one that
  knows of more checks stays. A check-off that the phone hadn't heard of always wins
  over it, and so keeps its items.
- **`history` decides which times there are.** An entry for another time, such as
  one that an older build put back, doesn't show, and a time without an entry, such
  as one that an older build added, shows without items.
- **A phone leaves alone** an `itemHistory` that it can't read, as a build from
  before [projects](#projects--2026-12-28) does with one whose lists have items
  beneath others, and one from before
  [permanent deletion](#permanently-deleting-a-task--2026-12-30) with one that says
  which tasks its items were.

**Rejected:** keeping it in `history`, which a build from before this writes back
without what it doesn't know, and an item for each turn in a
[field of items](app-sync/README.md#items), whose IDs and clocks take several times
the room.

## Projects — 2026-12-28

**Decision (agent):** A [project](product-brief.md#projects--2026-12-27) is a `task`
with `isProject`, and each task in it is a `task` whose `project` names it. So a task
that moves keeps its photo, its checklist, and what the other person changes
meanwhile.

**Copies:** a [feed](#what-each-phone-receives--2026-12-25) decides who may see a
record from that record alone. So a task in a project has its own copy of the
project's `list` and `private`, and in `assignedBy`, who assigned it.

- **Going into a project** writes `project` and, if the task or the project is
  private, `private` at once. So a task that goes into a private project reaches the
  other phone as a removal and nothing more. It writes `list` with it, so the task
  goes there even after an earlier move by the other person, whose phone was offline
  too.
- **Moving, hiding, or showing a project** writes the copies of every task in it,
  those that can still be [put back](#deleted-tasks--2026-12-26) included.
- **`assignedBy` goes along** only when `list` does, or when the task already has it.
  Written on a task without one, it would undo a mark that another phone of the same
  person, on a build from before the
  [marks](#whose-mark-hides-a-task--2026-12-28), makes meanwhile.
- **The project's own record decides** whose list its tasks are on and whether they
  are private. A phone that holds a task and its project, and finds that they differ,
  as when the other person moved the project meanwhile, shows the task as the project
  is, and writes the copies again, also of the tasks that went with a deleted project.
  That write turns off "Right now", so it notifies nobody.
- **Copies written again never show anyone more,** since no person asked for them. A
  task that its person hid isn't in a project that both see, so nothing makes it
  visible. And each such write is only just later than the copies it replaces, so it
  loses to whatever someone did since that the phone hasn't heard of, such as hiding
  the project.
- **A project holds up to 200 tasks,** those that can still be put back included. Two
  phones can each add that many apart, and the project with all of them still fits
  in one push of 500 records. The server can't count them, since it checks a record
  alone.

**Where a task shows** that names a project follows from the two records, so both
phones agree, whichever of them holds the project:

| The project | The task shows |
| --- | --- |
| Is there | In it |
| Is private, deleted or not, and the task is visible, from the other person or on their list | On its own `list` |
| Is visible, and the task is private | On its own `list`, still hidden |
| Was deleted, along with the task | Nowhere, until someone puts the project back |
| Was deleted by someone who didn't have the task yet | On its own `list` |
| Isn't on this phone, and the task is on its person's list or was assigned | On its own `list` |
| Isn't on this phone, and the task is neither | Nowhere: the project was hidden, and its person's phone is about to hide the task too |

**Dates:** a task whose `project` isn't `null` has no `start`, `due`, `notifyAt`,
`snoozedUntil`, `remindEvery`, or `repeats`, whatever they hold, as when the other
person sets one while the task goes into the project. So the server needs no other
record to schedule nothing for it and leave it out of the badge. One that shows on its
own list because its project is gone writes `project: null` with its next edit in the
form, with a swipe into [Someday](#someday--2026-12-31), or once the project is
[gone for good](#permanently-deleting-a-task--2026-12-30).

**Order:** the least `position` comes first, as in a
[checklist](#checklists--2026-12-26), so tasks that two people add at the end settle
as if they had been added in turn.

**Deleting a project** writes `deletedTasks`, the IDs of the tasks in it, beside
`deleted`, and nothing on the tasks. It counts only while it has the same clock, or on
[one that was skipped](#templates-and-entries--2026-12-29), a clock no earlier than the
skip's. So one write takes the project and all its tasks, and one brings them back. A
task that the other person moved out meanwhile stays where they put it, and one that
they added or moved in meanwhile comes onto the list. Put back, the project has that one
too.

**Turns of a repeating project** are those of a
[repeating task](#repeating-tasks--2026-12-26), whose checks are the `completedAt` of
each task in it and the `done` of each of their items:

- **Checking it off,** or skipping a turn, writes `completedAt: null` and
  `done: false` on every task and item in it.
- **When a missed turn moves,** nothing is written. A completion counts only if its
  clock is no earlier than when the turn took over, as an item's check does.
- **`turnChecks`,** on each task, holds what was checked off of it, if anything, in each of
  the last ten turns done, by the time that the turn was:
  `{"turns": [{"done": 1798000000000, "completedAt": 1797990000000, "completedBy": "…", "checked": ["…"]}]}`.
  Putting the project back writes that again. On the project's record, the IDs of
  every item in it could pass the push limit.
- **Turns that nobody did** are there too, the last ten of them, in a list of their own,
  `passed`. In the same form, each has who completed the task in a turn that was skipped
  or made way, and as `done`, a time by which that turn had ended. The
  [server](#scheduling-notifications--2026-12-25) tells of what was done in them, and
  goes by them to tell one turn from the next. The edit that would lose this writes it:
  one that checks the project off or skips a turn, writes its dates, takes the task out,
  or completes it again.
- **The write of a `passed` entry** is only just later than the `turnChecks` it adds to,
  so it never replaces what another phone kept of a turn done. The server reads each one
  that a push brings, even one that loses. A build from before `passed` drops the list
  with the next turn done, and keeps nothing of a turn that had nothing checked off.
- **The history** is the project's
  [`itemHistory`](#what-was-checked-off--2026-12-27), whose lists hold a task with
  items as its text and theirs, `[3, [4, 5]]`. The digits then go down the list,
  each task before its items. A build from before projects leaves such a history
  alone.
- **Which task each was** is there too since 2026-12-30, so that
  [permanently deleting](#permanently-deleting-a-task--2026-12-30) one can take it out.
  The history then has `tasks`, a list of IDs, and a task's place in that comes last, as
  in `[3, [4, 5], 0]`. The next write to a history from before adds the ID of each task
  whose title only one of the project's tasks has.
- **An edit to a task in it** that would lose what tells of a turn that made way, such
  as its first check in the new one, a new title, or moving it out, first writes that
  turn's entry on the project, in the same edit.

**While one phone adds or moves a task into a project,** the other, offline:

| Meanwhile, the project was | Outcome |
| --- | --- |
| Moved to the other list | The task is in it there |
| Hidden, and the task is its person's own | In it, and hidden. If the other phone got the task first, it shows it nowhere, and drops it once a phone of the project's person has synced |
| Hidden, and the other person added the task | On the list of the project's person, visible to both, since an assigned task is never private |
| Hidden, and the other person added the task and then deleted the project | On the same list, since their phone hears no more of the project and can't tell that the task went with it |
| Shown to both, on another phone of the person who added the task while it was hidden | On their list, still hidden |
| Moved to the other list and hidden there | On the list that the project was on |
| Completed | In it, still to do. The project stays in Completed, and its count says that a task is left |
| Checked off, when it repeats | In it, for the next turn |
| Deleted | On the list, and hidden there if the project is and the task is its person's own |

A task that one person takes out of a project while the other moves the project
goes to the list that the later of them picked. One put into two projects goes into
the one picked last, unless the other person took it and hid it first. One that its
person hides while the other puts it into a project on the same list stays hidden, on
the list, whichever was later. So does one that its person hides on one phone and puts
into a project that both see on another.

**Rejected:**

- **A list of tasks on the project's record,** which could say that a private task is
  there, and where two people's moves would have to agree on two records.
- **`deleted` on each task of a deleted project,** which would also delete one that the
  other person moved out meanwhile.
- **Having the server fix the copies,** since it makes no clocks. The accepted cost is
  that a task added to a project, while another phone of the same person hides it, can
  reach the other person's phone for a moment, which doesn't show it.

## Deleted tasks — 2026-12-26

**Decision (agent):** A deleted task's record stays for 37 days, on the server and on
each phone that [may see it](#what-each-phone-receives--2026-12-25), with everything it
held. So putting it back takes one field, whichever phone does it.

- **The 30 days** in which it
  [can be put back](product-brief.md#deleted-tasks-wait-30-days--2026-12-26) run
  from the time on the clock of `deleted`, each of them 24 hours, so they end at
  one moment on both phones. Each phone works out what is left, and nothing is
  written when they are over.
- **Seven days later** the server [erases](app-sync/README.md#erasing-a-record) the
  record, so that a task that a phone without a connection put back in time stays. It
  looks at startup and then once a day, by its own clock, so the record can last a day
  longer. A put back that comes later is dropped, and the task leaves that phone too.
- **What goes with it** is what
  [permanently deleting it](#permanently-deleting-a-task--2026-12-30) takes. But its
  project's `checklist` gets nothing, so the project's history still lists it.
- **An entry that was taken back** goes as long after that, unless someone had changed a
  task of it, since it is then [there again](#templates-and-entries--2026-12-29).
- **Tasks deleted before `deletedBy`** can be put back too, by an updated phone,
  and name nobody. A build from before it shows a task again once it is put back.
- **Its photo** stays on the server and on each phone that has it for as long. A phone
  that lacks it fetches it only once the task is put back.

**A template that nothing uses** goes too, with a project's tasks, once the server has
found it unused for seven days. No entry of it is left by then, done or deleted, nor any
pick that leads to it. The server keeps since when in its `unused_templates` table. The
seven days are for an entry that a phone made without a connection, which could otherwise
never have its template back.

**Reverses** the choice of 2026-12-26 to keep the record and its photo for good, for
[jubishop/honeydo#125](https://github.com/jubishop/honeydo/issues/125). Then, a phone that
was off meanwhile could send the task again. Now the server never takes a record whose ID
was erased.

**Rejected:** erasing it as the 30 days end, which would drop a put back that was made in
time but hadn't synced.

## Permanently deleting a task — 2026-12-30

**Decision (agent):** [Permanently deleting](product-brief.md#permanently-deleting-a-task--2026-12-29)
a task [erases its record](app-sync/README.md#erasing-a-record). The server drops the
record and leaves a removal in each feed that carried it, so nothing can bring it back or
use its ID again, but restoring a backup from before.

- **What goes** is what putting it back would bring back. The phone asks for each entry
  that was deleted along with a completed one by itself, so that one that was put back
  keeps no other. It asks for a project with its `deletedTasks` as one.
- **The server lets go** only of what is deleted as it hears of it, and of the tasks that
  went with such a project. If the project was put back and deleted again since, with a
  task that the phone doesn't name, it keeps all of them, since nothing would show that
  task or put it back without the project. It also drops its own rows about the task, so
  nobody hears of it and no badge counts it.
- **In a project's history,** a removal of the task from the project's `checklist` says for
  good that it is gone. A build from before this takes such a removal too. Each phone
  leaves out of the history whatever names a task that was removed. So it stays out though
  the other phone, which hadn't heard, writes the history with it again. The phone that
  permanently deletes it also writes the history without it, only just later than the last
  write, by 1 of its counter. So a check-off that the phone hadn't heard of wins, and so does
  [a turn that made way](#what-was-checked-off--2026-12-27), which nothing else would tell of.
  The removal counts only on a phone that doesn't hold the task, so one that the server kept,
  since a put back reached it first, is in the turns from then on.
- **In a history that the phone hears of only later,** as when the other person had just
  moved the task into a repeating project and finished a turn with it, the phone that
  permanently deleted it does the same as a sync ends. For that it keeps the task's ID in a
  table of its own, until the server gives the task back. Each later permanent deletion on
  that phone drops the IDs that are over 180 days old, so a history that comes after that
  can go on listing the task.
- **A hidden project's history** can list the task for good. When the other person had moved
  it into a project that only they see, the phone that permanently deleted it never hears of
  that. It takes the task out only if they show the project while it still has the ID.
- **Its project's entry** counts as changed by that removal, so putting back what made the
  entry doesn't take it.
- **What it had scheduled** [stays](#what-an-erased-entry-had-scheduled--2026-12-30), as
  does its template while any entry, done and deleted ones included, or any pick leads to
  that.

**A task that is left over** from a project that is gone for good, as when one person added
it while the other deleted the project, gets `project: null`. Without that, the phone of the
person whose list it isn't on would take the project for hidden, and
[show the task nowhere](#projects--2026-12-28). It gets that from:

- **The phone that permanently deletes the project,** for each such task that it has.
- **The phone of the task's own person,** which knows that the task isn't in a project that
  they hid, once a sync ends with the project missing. Until then, the project could be
  yet to come. So a task that they added to a project which the other person took and hid
  meanwhile stays on their list too.
- **Any phone,** once nobody can put the project back.

Each write is only just later than the one that put the task in, so it loses to a move into
another project.

**Rejected:** the task's ID on each past turn from before, which nothing says for sure; a
field of its own for the tasks that were removed, which each phone would have to pull
everything for once; and having the server tell each person's phones what was permanently
deleted, which would reach a hidden project's history too, but would change the shared sync
code for a rare case that leaves only a title and its items.

### What an erased entry had scheduled — 2026-12-30

**Decision (agent):** The next entry comes once, though someone who hadn't heard that the
entry before it is gone for good puts that one back, which
[takes the next one away](#templates-and-entries--2026-12-29). The server refuses the put
back and takes the rest, and nothing is left to make another.

- **The phone that hears of both** brings the next entry back, by a `deleted: false` only
  just later than what took it away. It is whichever syncs last: the one that permanently
  deleted the entry before, or the one that put that back. Each keeps the ID of that entry in
  its `keptNext` table until a sync ends with nothing left to send, by when the server has
  answered.
- **It does nothing** if the server kept the entry before, which then calls for its next one
  by itself, or if someone did that again after they put it back, since what this made
  stays. Nor does it while it lacks the next entry's template, since the other person then
  [hid them all](#templates-and-entries--2026-12-29), and can have the entry before still.
- **When someone does the entry before again** without having heard that it is gone, that
  makes another next one, beside the one that the other phone brings back. If they put it
  back once more, each phone can bring back a different one. So the phone that did it again
  keeps the ID too, and one that brought an entry back looks again once it has sent that.
  Whichever hears of both takes the later one away, unless someone changed that. For this,
  what was brought back still counts as made.
- **If the routine went on from the first one,** as when the other person did, skipped, or
  changed it or a task of it, no other comes back beside it.
- **A put back that comes after the 37 days** fares the same, since its phone keeps the ID
  as long.
- **A next entry that is still [owed](#templates-and-entries--2026-12-29)** is made by the
  phone that permanently deletes the entry before it, whosever list that is on. Its ID is
  the one that any other phone would give it.

**Accepted:** neither phone can tell when someone put the entry back and then ended the
routine, as by deleting it, before the other's permanent deletion. The next one then comes
back too, and they can delete that. Nor does a phone look again when it had nothing to bring
back. If someone then does, skips, or changes the next entry while the other person, who
hasn't heard, does the entry before again, the routine goes on from both, as it does when
nobody permanently deleted anything. The same goes if they then permanently delete the next
entry that this made, though the routine goes on, since nothing is left to tell so.

**Rejected:**

- **Having the next entry count as changed at once,** as the entry before it is permanently
  deleted. If the server keeps that one, or someone had done it again, there would be two
  next entries, and the routine would go around twice from then on.
- **Having the server refuse to take the next entry away,** since it checks a record alone.

## What each phone receives — 2026-12-25

**Decision (agent):** Each person has a change feed of their own, with its own
feed ID, sequence numbers, and `head`. A person's feed carries a task or template that
has a `list` when it is on their list or isn't private. The server applies that rule
to the whole task before and after each merge that changes it, in the push's
transaction:

| Before | After | The person's feed gets |
| --- | --- | --- |
| Carried | Carried | The task, at the next number |
| Not carried, or new | Carried | The task, at the next number |
| Carried | Not carried | Its removal, at the next number |
| Not carried, or new | Not carried | Nothing |

- **Made private:** a removal holds only the task's type and ID. The phone
  deletes the task, and the photo unless another task it holds names it.
- **While private:** the other person's `head` stays as it was, so their cursor,
  ETag, and held pull show nothing of it, not even a gap in the numbers.
- **Made visible again:** a pull always sends whole tasks, so it arrives with
  everything written meanwhile, and the phone then fetches its photo.
- **Photos:** the server gives a person a photo only while their feed carries a
  task that names it, and otherwise answers 404, as for one it lacks.
- **A replaced photo** leaves the task on the server as soon as the rest of the
  edit arrives, and the new one takes its place once it uploads. Until then the
  other phone shows none. Otherwise a task shared meanwhile would show the photo
  it had while it was private.
- **Rejections:** the server's copy goes back with a rejection only if the
  person's feed carries it.
- **Never sent too soon:** a phone creates a task in one write and pushes edits
  oldest first. A write that has to go again, because the server lacks a photo
  it names, takes the task's later ones along. So the server learns that a task
  is private no later than it learns anything written while it was.
- **When a phone pushes a task its person's feed doesn't carry,** as after a
  restore or a write to a task it no longer holds, the server adds the task's
  removal to that feed, unless one is still on its way to that phone. If a
  restored backup is from before a task was made private, the other phone can
  show it again, as it was then, until its owner's phone syncs.

**Rejected:** one feed that leaves out the other person's private tasks, whose
moving `head` would tell that something had changed.

## Merge outcomes — 2026-12-25

These follow from the shared merge, where each field keeps its latest write, and
the rules above. Where a row names an assigner, the task is on the other
person's list. A task of that person's own fares the same, except that nobody is
told it is done. One that is deleted waits in
[Recently Deleted](#deleted-tasks--2026-12-26) with what both did.

| Situation | Outcome |
| --- | --- |
| Completed while its assigner edits it | Completed, with the edit |
| Completed while its assigner deletes it | Deleted. The assigner is told it is done only if the completion reached the server first. Put back, it is in Completed |
| Deleted while its assigner edits or completes it | Deleted |
| Deleted by both people | Deleted at the later time, by whoever that was |
| Deleted and put back while the other person edits it | Back, with the edit |
| Put back in time by a phone that syncs only later | Back, if that reached the server within 37 days of when it was deleted, and otherwise gone from every phone |
| Edited on a phone that syncs only once it is gone for good | Gone |
| Put back while the other person permanently deletes it | Back, for both, if that reached the server first, and otherwise gone from every phone |
| Edited or completed while the other person deletes and then permanently deletes it | Gone |
| An entry put back while the other person permanently deletes it | As for any task. If it is gone, one next entry [stays](#what-an-erased-entry-had-scheduled--2026-12-30), even if someone did it again after putting it back |
| Finished again, as a repeating project, while the other person permanently deletes a task of it | Done. No turn of its history lists the task |
| Put back by one person while the other, who had put it back too, deletes it again | Whichever was later |
| Completed by both people | Completed at the later time, by whoever that was. The assigner is told, unless their own reached the server first |
| Assigned back while its first assigner edits it | On the first assigner's list, with the edit. A switch both changed keeps the later write |
| Assigned back while its first assigner deletes it | Deleted, on the first assigner's list |
| Moved by both people to their own list, as after one had sent it to the other | On the list of whoever moved it last, as their own |
| Completed while the other person moves it to their own list | On that list, in Completed, with who did it |
| Completed while its assigner takes it out of a project | On the same person's list, in Completed. The assigner is told |
| Completed before its assigner, whose phone hadn't heard, checks off its repeating project or skips a turn of it | Open, for the next turn. The assigner is told |
| Made private while the other person moves it to their own list | On that list, whichever was later, and visible to both unless they hid it there |
| Made private on one phone after another of the same person's moved it to the other list and back, or into a project and out | Private |
| Made private while the other person edits, completes, or deletes it | Hidden from them all the same, with what they did |
| Completed on one phone and assigned back on another of the same person's | On the other list, in Completed |
| Given a start on one phone and an earlier due date on another | It waits for its start |
| Put into Someday while the other person gives it a date, a repeat, or a timed notification, or snoozes one | On the list, or in Upcoming for a start to come, with that, whichever was later |
| Put into Someday while the other person takes one of its dates away | In Someday, unless the date went later, which leaves it on the list |
| Put into Someday while the other person completes or deletes it | In Completed or Recently Deleted. Put back, it is in Someday |
| Put into Someday while the other person checks it off, as a repeating task | On the list or in Upcoming, for its next turn, but it repeats no more |
| Put into Someday while the other person moves it to the other list | In Someday there |
| Put into Someday while the other person puts it into a project | In the project. Taken out, it is on the list |
| Snoozed while its assigner changes when it is due | It notifies at the new time, and at the snooze's too if that was the later edit |
| Completed while the other person turns "Until it's done" on or off, or changes its interval | Completed, with no more reminders. Put back, it goes on as the other person left it |
| Snoozed while the other person turns "Until it's done" on or off, or changes its interval | Reminded once the snooze ends, and from then on as the other person left it |
| "When it starts" turned off on one phone and "When it's due" on another, with "Until it's done" on | No reminders. The form shows "Until it's done" as off, and it stays off once the task has a reminder again |
| Marked done from a notification while its assigner moves the due time | Done, with the moved notification canceled once the server knows |
| Marked done or snoozed from a notification after it was deleted | Deleted, with no notification |
| Marked done or snoozed from a notification before the phone has pulled the task | The phone writes only what that action does, and shows the task once a pull brings the rest |
| A repeating task checked off while its assigner edits it | On its next turn, with the edit. A date they changed later stands for that turn |
| A repeating task checked off while its assigner deletes it | Deleted. Put back, it is on its next turn |
| A turn moved on one phone and checked off on another | Done, and on whichever date was written last, which counts as moved only if the move wrote it |
| A turn moved on one phone while its start or reminder changes on another | Moved, with the later write of each. Later turns have the change if it is later than the move, and otherwise what was usual before it |
| One turn checked off on two phones, of one person's or of both | Done once, at the later time, by whoever that was. The assigner is told once, or never if their own reached the server first |
| A repeating task completed by an older build | Checked off as of then, once an updated phone of its person has it, by nobody known. The assigner is told once |
| Marked done from a notification for a turn that is done by then, or that made way for the next | Nothing changes |
| Marked done from a notification before the phone hears that its assigner moved the turn | Checked off |
| An entry checked off on two phones, of one person's or of both | Done once, with one new entry, as of the later check-off |
| An entry skipped on one phone and checked off on another | Done, with one new entry, as of the later of the two |
| An entry checked off while the other person edits the template | Done. The new entry has what the template had on the phone that checked it off |
| An entry put back while the other person changes or finishes the one it made | Back, and the one it made stays |
| An entry put back while the other person skips the one it made | Back. The one it made stays skipped, whichever was later, and the next one after that stays |
| An entry put back while the other person skips the one it made and then puts that back | Both back |
| An entry put back while the other person skips the one it made and permanently deletes the entry itself | Gone. The one it made stays skipped, and only the next one after that is left |
| An entry put back, and then checked off or skipped on a phone that hasn't heard | Done or skipped, with a new entry once a phone of its person has both |
| An entry put back by both people, of whom one had checked it off again before the other put it back | To do, and what that check-off made stays. The next check-off makes another only if that one was done, skipped, or deleted, or went into a project |
| Both people pick one task for two others | Both schedule the same template |
| An entry checked off while its person hides it on another phone | Done, with a new entry, which is hidden once a phone of its person has both |
| Made private on one phone and assigned on another of the same person's | Assigned, and so visible. Each person is told what they would be had nobody hidden it |
| Different items of a checklist checked off by both people | Both checked |
| An item checked off while the other person rewords or moves it | Checked, with the edit |
| An item checked off or reworded while the other person removes it | Removed |
| Items added to a checklist by both people | Both, those added later below |
| A checklist reordered while the other person adds an item | Both |
| An item checked off while the other person completes or deletes the task | Both. Put back, the task has the check |
| An item of a repeating task checked off while the other person checks off the task | Unchecked for the next turn, unless the item was checked off later |
| A list dragged on one phone while the other person assigns to it | Both, with the new task above whatever was placed before it was assigned |
| One task dragged on two phones | The later drag |
| A list whose every task gets a new key from a drag with [no room](#order-of-a-list--2026-12-25), and a task in it dragged on another phone | The later of the two places that task, and the rest are in the first drag's order |

## Dates and times — 2026-12-25

**Decision (agent):** `due` and `start` each hold either a calendar date, such as
`"2026-12-25"`, or a time in milliseconds since the epoch. `notifyAt` and
`snoozedUntil` are always such times.

- **A time is one moment for everyone.** The phone that sets it reads it in its
  own time zone, and each phone shows it in its own.
- **A date is the same date everywhere,** and never notifies.
- **Due today and overdue** go by the time zone of the phone that shows them. A
  timed task is overdue once its time passes, and a dated one once its date
  does. The badge uses the zone its phone last
  [registered](#push-tokens--2026-12-25).
- **A task starts** at its time, or at midnight of its date in the zone of the
  phone that shows it. Each phone works that out for itself, so a start writes
  nothing.
- **A repeating task's next dates** are worked out in its rule's zone, where each
  time keeps its clock time.
- **Tomorrow at 8:00 AM** is that time on the next calendar day in the zone of
  the phone where someone snoozes.

**Why:** One field can't merge into one edit's date with another's time. With a
fixed moment the server needs no time zone to schedule it, and it comes once,
wherever the two people are.

**Rejected:** times that follow the local clock, so that 5:00 PM stays 5:00 PM
on a trip. The two phones could then disagree about whether a task is overdue,
and the server would have to follow each phone's travel to send at the right
moment.

## Scheduling notifications — 2026-12-25

**Decision (agent):** The server keeps a table of notifications, each keyed by
its task and time, and brings it up to date with the task in the transaction of
each push that changes one. A new assignment is one with a later clock on
`notifyNow`, which every assignment writes and nothing else does. Taking a task out
of a project can write `list` alone, and hiding one can write `assignedBy`, neither
of which assigns it. The time of a notification that goes at once is when the server
took the push.

| Notification | Comes | Goes to |
| --- | --- | --- |
| Due | At `due`, when that is a time and `notifyWhenDue` is on | The person whose list it is on |
| Start | At `start`, when that is a time and `notifyWhenStarts` is on | The same person |
| Chosen | At `notifyAt`, and [again and again](#reminders-until-a-task-is-done--2027-01-01) after the last due, start, or chosen one, when `remindEvery` holds an interval | The same person |
| Snoozed | At `snoozedUntil` | The same person |
| Assigned | At once, when a push brings a new assignment with `notifyNow` on | The same person |
| Done | At once, when a push completes an assigned task, or adds a completion to its history or `turnChecks`, with `notifyWhenDone` on, unless `completedBy` says that its assigner did it | `assignedBy` |

- **Moving and canceling:** a changed time replaces the waiting notification.
  Completing or deleting the task drops what waits, and moving it to the other list
  leaves only what its new switches ask for. "Done" waits only until the
  completed task is put back.
- **Only times still ahead:** due, start, chosen, and snoozed ones come only if the
  latest write they rest on, by its clock, came before their time. They rest on
  their own fields, `list`, `completedAt`, and `deleted`. So a time set in the
  past, or a completed or deleted task put back after its time, notifies no one.
- **Late ones go at once,** up to 24 hours after their time, and are then
  dropped. Of a task's due, start, chosen, and snoozed ones, only the latest
  goes, since it would replace the others on the phone anyway (2027-01-01). That
  covers a server that was down and a time that passed before the phone that set
  or snoozed it could sync.
- **Once:** a notification stays in the table, marked sent, until 24 hours after
  its time, past which nothing late goes. When two of a task's fall at one time,
  only the first in the table above is sent. One that went to whoever's list the
  task was on before doesn't count, so a task assigned offline before its time
  still reminds its new person. Completing a task again after putting it back is a
  new completion, so it tells its assigner again.
- **Each turn of a repeating task** that moves, or whose missed turns add up,
  calls for its own due, start, and chosen notifications, though nothing writes its
  dates. Those of a turn after the written one rest on every date and the rule
  too, and one that moves stops calling for any once the next takes its place. The
  server schedules the turns up to the next one that is all still to come, and the
  one after a moved turn, whose own times don't say when later ones' come. The
  `turns` table says when to do so again. A task that stays overdue calls for only
  its written turn's.
- **"Done" comes once for each time done.** A push tells of it when the task has
  been done more times than before, by a write since it was assigned. So moving an
  older build's `completedAt` into the history tells nobody again. Nor does putting
  a repeating project back, which gives its tasks back what completed them.
- **A task in a repeating project** counts as done once more when a push brings a
  completion from after the last one that the server knew of, by the latest write to
  `completedBy`, which stays when the task is cleared. It comes in `completedAt`, or once
  its turn ended, in `turnChecks`. It counts even if another phone, which hadn't heard,
  ended the turn and synced first, whose later write clears it.
  - **After one that the server knew of,** it counts only if the server had the task open
    again before it, or if a turn ended in between. So one done twice in a turn, as on
    two phones, counts once. Nor does a completion count again when a phone that hasn't
    heard that someone took it back finishes the project with it.
  - **A turn ended in between** if `turnChecks` has one that did, if the project's dates
    were written since, or if a missed turn made way since, by those dates or, once they
    are newer, by the missed turns in `itemHistory`.
- **Told to nobody:**
  - What was done before the other person did it in a later turn, when theirs reached the
    server first, since only the last completion that the server knew of tells it what it
    had heard.
  - What a phone on a build from before [`passed`](#projects--2026-12-28) did in a turn
    that made way or was skipped before it synced, as nothing says who did it. So too
    what it did again, when nothing it sends says that a turn ended in between.
  - What was done after the other person's phone, with its clock set ahead, ended the
    project's turn, until the real time passes that phone's. Completions are compared by
    each phone's own time. The owner
    [accepted this](https://github.com/jubishop/honeydo/issues/121) on 2026-12-29: it takes
    an iPhone whose owner turned off automatic time and set the clock ahead, it costs one
    notification and nothing of the task or its history, and a fix would add more special
    cases to what counts as done.
- **A task that left its project** by the time the server hears counts as it would
  there, both when the project gave it back a completion and when it was done again.
- **The `turns` table** also says when a task that
  [goes on reminding](#reminders-until-a-task-is-done--2027-01-01) is due for its next
  repeat (2027-01-01).
- **Waking:** the sender sleeps until the next time in either table, the next
  midnight on any registered phone, or a commit.

**Why:** Working out what should wait from the task itself, rather than from
each kind of edit, gives the same schedule however edits arrive and merge.

### Reminders until a task is done — 2027-01-01

**Decision (agent):** `remindEvery` holds how often the last of a task's due, start, and
chosen reminders comes back, as the
[brief](product-brief.md#reminders-until-a-task-is-done--2027-01-01) says. It is one field,
so two edits can't merge into half of each:

```json
{"every": 2, "unit": "hour", "zone": "America/Los_Angeles"}
```

- **`every`** is 1 to 999, and **`unit`** is `hour`, or any of a
  [rule's](#repeating-tasks--2026-12-26).
- **`zone`** is the time zone of the phone that set it, where days, weeks, months, and years
  keep the clock time of the reminder that they count from. In a month without its day, one
  comes on the last. Changing the number or the unit keeps the zone.
- **The pause** of an interval under 24 hours goes by where the person whose list it is on
  was when a phone of theirs last [registered](#push-tokens--2026-12-25). The `person_zones`
  table keeps that, even after the phone drops its token, and since when. Once it changes,
  the server works out their tasks that pause again, and sends nothing for a time from before
  that. Until a phone of theirs has registered, `zone` stands in. An interval of 24 hours or
  more has no pause.
- **The server alone** works out the repeats, in `Reminders.swift`, from the record and the
  time. It keeps in the table only the next, and the one before while it can still go late.
  A repeat rests on everything that decides its time, so an edit that changes that brings no
  repeat from before it.
- **They count on** from the last reminder of the latest turn whose reminders have all come.
  A snooze that ends after that holds them until then. So an edit to the interval alone leaves
  a snooze as it is.
- **They are of the kind "chosen"** in the table, since a server rolled back to the release
  before them would stop sending at a row of a kind it doesn't know.
- **An interval with nothing to begin from** reminds nobody, as when two phones each turn off
  one of its reminders. The form shows it as off, and writes `null` once the task gets a
  reminder.
- **An older build** leaves the field alone, and its phone gets the repeats all the same. When
  it makes a [template's entry](#templates-and-entries--2026-12-29), that lacks the interval,
  so each of its reminders comes once. What it sets for "At another time" comes once too, and
  is where the repeats begin if someone turns on "Until it's done" before then.

**Rejected:**

- **A row for each repeat to come,** which have no end.
- **Having the phone repeat them,** which couldn't stop once the other person does the task.
- **The zone where the interval was set for the pause,** which would wake someone who
  travels.

## Sending notifications — 2026-12-25

**Decision (agent):** The server sends straight to Apple's push service (APNs)
as
[Screenr's worker does](https://github.com/jubishop/screenr/blob/main/docs/notifications.md#push-delivery),
with the same settings, connections, signing, handling of each response, and
retries, except as below. Without the settings, as in development, it sends
nothing.

- **To each phone:** when a notification's time comes, one transaction marks it
  sent and queues it for each phone registered to its person. With none
  registered, nobody is told later.
- **Before each try,** the server checks that the task still calls for it. A
  retry stops 24 hours after the notification's time.
- **A repeat replaces the first:** if the server stops between sending one and
  recording that, it sends it again, and its collapse ID makes the phone show one.
  That is `<task ID>:<time>` for an "Assigned" or "Done" one. All of a task's reminders
  have `<task ID>`, so that each also replaces the one before it, and a new one drops any
  that still waits for another try (2027-01-01).
- **Already done here:** while the app is open, it shows no reminder for a task
  that its own copy says is done or gone. After each sync it clears delivered
  reminders and "Assigned" notifications for tasks no longer open on its
  person's list.

### Push tokens — 2026-12-25

**Decision (agent):** Once someone allows notifications, the app registers its
token under its install ID, with the APNs environment, the bundle ID, and the
phone's time zone, such as `America/Los_Angeles`. It does so each time it is
opened, at launch or from the background, and whenever one of them changes,
retrying until the server has it.

- **One token per install, one install per token:** registering replaces the
  install's earlier token and removes the token from any other install.
- **Dropped,** with any push still queued for it, when APNs says a token no
  longer reaches the app, as after a reinstall, when the app finds that
  notifications were turned off, when the phone
  [changes hands](#people-and-phones--2026-12-25), and, for every phone, in a
  [restore](#restoring-a-backup--2026-12-26).

### What a push holds — 2026-12-25

```json
{
  "aps": {
    "alert": {"title": "Call the plumber", "body": "Due now"},
    "badge": 3,
    "sound": "default",
    "category": "REMINDER"
  },
  "taskID": "3F2A6B1C-0D4E-4F5A-9B6C-7D8E9F0A1B2C",
  "turn": "2026-12-25",
  "written": 1798000000000
}
```

Only a repeating task's has `turn`, the date of the turn it is about, and
`written`, the time on the clock of the latest write to its `due` or `start`. Once
the task has moved past that date, the phone clears the notification, and its
buttons do nothing. A task that repeats after it's done can go to the same date or
an earlier one, so there any later write does the same. While the phone's own write
is older than `written`, it has yet to hear of a new date, and the buttons work.
Done on a turn whose day is still to come passes over a missed one that hasn't made
way yet, unless each is to do. A snoozed notification is about the turn of the last
reminder before the snooze.

| Notification | Title | Body | Category | Buttons |
| --- | --- | --- | --- | --- |
| Due | The task's | "Due now", or "Overdue" when over 10 minutes late | `REMINDER` | Done, In an hour, Tomorrow at 8:00 AM |
| Start | The task's | "Starts now", or "Started" when over 10 minutes late | `REMINDER` | The same |
| Chosen | The task's | "Reminder", or "Overdue" once the task, or the turn it is about, is [overdue](#dates-and-times--2026-12-25) where the phone is | `REMINDER` | The same |
| Snoozed | The task's | "Reminder" | `REMINDER` | The same |
| Assigned | "*Name* assigned you a task", or "a project" | The task's title | `ASSIGNED` | Done |
| Done | "*Name* finished a task", or "a project" | The task's title | `DONE` | None |

It holds nothing else of the task. The title is cut to fit APNs' 4 KB, and Apple
can read it, since hiding it takes an app extension, which
[v1 leaves out](product-brief.md#core-only-in-v1--2026-12-25).

**Buttons** run in the background. The app writes an ordinary edit and pushes it
in the time iOS gives it. In case that fails, it first asks iOS for a background
task that needs a network, since iOS can suspend it once that time is up, and it
cancels the request once the edit is sent. iOS chooses when the task runs, so
the edit goes at the latest when the app is next opened. Until then the server
doesn't know, so a snooze can come late. On a task that is done, deleted, or on
the other list as far as the phone knows, a button syncs first, since someone may
have put it back, and does nothing if none did. A button pressed before the
phone's first unlock after a restart, when the app can't read its database, makes
its edit once it can, stamped with the time it was pressed.

### The badge — 2026-12-25

**Decision (agent):** The badge counts the open tasks on the person's list that
are [due today or overdue](#dates-and-times--2026-12-25), private ones included, and a
repeating one once, by the turn it is on.

- **The phone** sets it from its own copy after each edit and sync, and at
  midnight while the app is open.
- **The server** keeps the last count it sent each phone. It counts again in the
  [merge hook](#the-server), for each task a push changes, and at midnight in
  each phone's time zone. It then queues a push of only `{"aps": {"badge": 2}}`
  for each phone whose count differs. Every alert carries the count too.
- **The phone that made the edit,** which its clock names, gets no such push.
  The server only records the new count for it. A service that waits for commits
  couldn't do this, since it can wake once for two phones' edits.
- **Delivery:** these pushes go at priority 5, last 24 hours, and share the
  collapse ID `badge`. Apple's pages disagree on what waits for a phone that is
  off:
  [one](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns)
  says one push for each app,
  [another](https://developer.apple.com/documentation/updates/usernotifications)
  that collapse IDs allow several (checked 2026-12-25). In the worst case a
  badge push replaces a waiting alert, whose task the app still shows.

## Restoring a backup — 2026-12-26

**Decision (agent):** As in
[Groceries](https://github.com/jubishop/groceries/blob/main/docs/sync-design.md#restoring-a-backup),
a restore runs `rotate-feed` before the server starts on the restored database.
In the transaction that gives the feeds new IDs, Honeydo's also:

- **Records the time.** The server sends nothing due, assigned, or completed
  before it, since it may already have.
- **Starts the time of each [unused template](#deleted-tasks--2026-12-26) over,** since
  something may have used it after the backup.
- **Drops every push token.** With a backup from before a phone
  [changed hands](#people-and-phones--2026-12-25), the server would otherwise
  send one person's private reminders to the other's phone.

**For a week after it,** the server erases nothing by itself. Someone may have put a task
back that the backup still has as deleted, over 37 days ago by now, and only the phones can
tell the server. Once it erased the task, it would refuse their copies for good. A week is
what a [put back](#deleted-tasks--2026-12-26) gets to reach the server anyway.

**Then open the app on each phone,** which
[registers its token](#push-tokens--2026-12-25) again and sends what the backup lacks. The
accepted cost is that a phone gets no notification until then.

## Requests — 2026-12-25

**Decision (agent):** Honeydo's server answers Groceries' requests at
`honeydo.jubishop.com`, with `Honeydo` in place of `Groceries` in header names
and `HONEYDO` in settings. `Honeydo-Member` carries the person's ID. It adds:

| Request | Purpose | Success |
| --- | --- | --- |
| `GET /v1/people` | The two IDs and names, the owner's first. Needs no `Honeydo-Member` | 200 `{"people": [{"id": …, "name": …}]}` |
| `PUT /v1/devices/<install ID>` | Register a push token for the person: `{"token": …, "environment": "production", "topic": …, "timeZone": …}` | 204 |
| `DELETE /v1/devices/<install ID>` | Drop it | 204, even for an unknown one |

A pull's response gains `"removed": [{"type": …, "id": …}]`, left out when
empty.

| Limit | Value |
| --- | --- |
| Title | 1 to 200 characters after trimming |
| Note | 5,000 characters |
| Position | 1 to 100 digits, not ending in 0 |
| Between a repeating task's turns | 1 to 999 days, weeks, months, or years |
| Between reminders until a task is done | 1 to 999 hours, days, weeks, months, or years |
| Late notification | 24 hours |

Photos keep Groceries' limits but aren't cropped: the phone shrinks the whole
picture to [fit them](ios-app.md#photos).

## What the shared code must let an app define

[jubishop/project-starter#249](https://github.com/jubishop/project-starter/issues/249)
built the [`app-sync` bundle](app-sync/README.md) from this list, and the
bundle's page gives the interface. For each part, the list says what the app
supplies, what the shared code guarantees, and how Groceries fits with its
behavior, stored data, and wire format unchanged.

### Feeds

**The app supplies:**

- The feeds, each with a fixed name, and which one each member reads. Honeydo
  has one for each person.
- A rule that says, from a feed's name and one whole merged record, and nothing
  else, whether the feed carries the record. Honeydo's is
  [above](#what-each-phone-receives--2026-12-25).

**The shared code guarantees:**

- **Separate feeds:** each has a random ID made with the database, a `head` from
  0, and consecutive numbers of its own. It holds at most one entry per record,
  either the record or its removal, and a new entry replaces the last at
  `head + 1`. Entries and heads commit with the push that caused them.
- **When an entry is added:** it applies the rule before and after each merge
  that changes a record, and adds what the
  [table](#what-each-phone-receives--2026-12-25) says to every feed. A merge
  that changes nothing adds nothing. The one addition is for a pushed record,
  changed or not, that the pusher's feed doesn't carry: that feed gets its
  removal, unless it already holds one numbered after the cursor the push sent,
  or holds one at all when the push sent no cursor.
  A push of an [erased](#deleted-tasks--2026-12-26) record isn't stored, and the
  pusher's feed gets the removal in the same way.
- **The cursor** stays `<feed ID>:<number>` and opaque to the phone. The
  request's member, never the cursor, chooses the feed. A cursor with another
  feed's ID, or past that feed's `head`, gets 410, on a pull and a push alike.
- **A page** holds the feed's entries after the cursor, in order, at most 500
  with removals counted. Records go whole in `changes`, and removals in
  `removed` by type and ID alone, and never both for one record, which has one
  entry. A pull from the beginning includes removals, since a reconciling phone
  may hold what they name. The last page's cursor names the feed's `head` as
  read in the page's own transaction.
- **ETags and held pulls** go by the feed's own `head`. A commit that leaves it
  alone never ends a held pull, changes an ETag, or shows in any response.
- **On the phone,** a removal deletes the record's row in the transaction that
  saves the page's cursor, and one for a record it doesn't hold does nothing.
  Writes to the record that wait in the outbox still go. A record that comes
  back arrives whole and merges as if new.
- **Rejections** carry the server's copy only when the pusher's feed carries it,
  and `null` otherwise.
- **Rotating** gives every feed a new ID. Phones reconcile as Groceries' do.

**Groceries** has one feed that both members read and that carries every record,
the default when an app gives no rule. Its stored feed ID, `head`, and each
record's `seq` are that feed's, so phones' cursors and ETags still hold. It
never has a removal, so its responses never have `removed`.

Changing a rule later needs a migration that applies the new one to every stored
record and adds the entries that differ.

### Photos

**The app supplies** which fields of which record types hold a photo's address,
and makes the JPEG itself, since Groceries crops and Honeydo doesn't.

**The shared code guarantees:**

- **Fetching:** with more than one feed, a `GET` answers only while the member's
  feed carries a record that names the photo, and otherwise gives the same 404
  as for a photo the server lacks.
- **Uploading** answers the same whether or not the server already held the
  photo.
- **When a record stops being carried,** the phone deletes its photo after the
  pull that brings the removal, unless another live record it holds names it,
  and drops a download that finishes later.
- **When it is carried again,** the phone fetches the photo as for a new record,
  even if an earlier `GET` got 404.
- **Replacing one,** when feeds differ, clears the field on the server until the
  new photo uploads. The clear has the clock just before the edit's, which every
  edit leaves unused, so the new photo wins. A photo field that can change must
  therefore allow `null`.
- **A record that names a photo the server lacks** goes again with the later
  writes to it that are ready, so none of them arrives first.
- **The sweep** keeps a photo that any record names, whichever feeds carry it.

**Groceries** has one feed, so a `GET` answers any member for any photo the
server holds, and a photo stays until the one that replaces it uploads.

### Records

**The app supplies** its record types and, for each field, its kind, limits,
value when absent, and whether it is immutable. It may add a check of a whole
record against the server's copy. Honeydo needs text, booleans, member IDs,
photo addresses or `null`, whole numbers or `null`, digits, and for `due` one
field that is a date string, a whole number, or `null`. A rule and both histories
are JSON objects, which Honeydo's own check reads.

**The shared code guarantees** that both sides read, store, and check records
from that one definition, and that a phone can write some fields of a record it
doesn't hold, keep that partial record, and push it. The server takes a partial
record too. It asks no one whether a member may make an edit.

**Groceries** supplies what it has today. Only it needs immutable fields, IDs
derived from fields, the zero and art guess clocks, writes that no person made,
`event`, a type kept out of every feed that waits and travels apart, and
`member`, a type that older builds still push and the server drops without
rejecting it. The interface has to leave room for these, each off by default.

### Members and installs

**The app supplies** its fixed member IDs, the one a phone uses, and iOS's
identifier for the device.

**The shared code guarantees:**

- Each install makes its own ID, and clocks carry that, never the member's. A
  member header with any but the app's member IDs gets 403.
- **A database that opens on another device,** or that has no device recorded,
  gets a new install ID and
  [keeps everything else](app-sync/README.md#a-phone-set-up-from-anothers-backup).
- **Changing a phone's member,** when the two read different feeds, fails unless
  a sync made for it has succeeded and nothing waits to be sent, the full push
  that follows a restore included. Otherwise one transaction deletes every
  record, photo, and cursor, sets the member, and keeps the install ID and
  latest clock. Requests under way for the first member end first or have their
  answers thrown away, and the next cycle pulls from the beginning.

**Groceries'** members read one feed, so changing keeps everything the phone
holds and its outbox. A phone set up before
[jubishop/groceries#152](https://github.com/jubishop/groceries/issues/152) keeps
its old member ID as its install ID until the update in
[jubishop/groceries#156](https://github.com/jubishop/groceries/issues/156) gives
it a new one.

### The server

**The app supplies:**

- The prefix of its header and setting names.
- Its own tables and migrations, in the same database.
- **A merge hook,** called for each record a push changes, in the push's
  transaction once the record and its feed entries are saved. It gets the record
  before, if any, and after, the fields the phone pushed with their clocks, the
  member, the client header, and the time of arrival. It can read records and use
  the app's tables, but not change records. If it throws, the whole push rolls
  back, even when it throws a reason to reject the record. Honeydo's updates its
  notifications and badge counts there.
- **A rotation hook,** in the transaction that rotates the feeds. Honeydo's does
  its part of [a restore](#restoring-a-backup--2026-12-26) there.
- Its own routes, each saying whether it needs a member, and its own
  long-running services.

**The shared code guarantees** that those routes pass the same checks and use
the same errors, request IDs, and failure reports. Those services can read and
write in transactions, wait until something commits, use the server's
replaceable time source, and stop with the server.

**Groceries'** merge hook keeps its `writes`, and its service is the daily sweep
of its events and those writes. It has no rotation hook or routes of its own. Its
database, whose `user_version` already counts its migrations, opens as it is.

### The phone

**The app supplies** the migrations that make and change every table in the
phone's database, using the bundle's
[helpers](app-sync/README.md#its-database) for the records' and sync's own, its
transport and time source for tests, and what to do with sync's problems.

**The shared code guarantees:**

- Its store refuses to open on a database whose migrations left out something it
  needs.
- An edit made while the app isn't active, even one iOS launched it for, can run
  cycles until nothing waits to be sent, the full push that follows a restore
  included, or time runs out, and says which. Honeydo calls that from a
  notification's button and a background task.
- An app sees what sync changed by observing the database, so it needs no hook
  there.

### The harness

**The app supplies** its server, its phones, and each phone's member. **The
shared code guarantees** the offline, lost-response, and fake-time controls that
Groceries' harness has, and a convergence check that compares each phone with
what its own member's feed carries. For Groceries that is every record.
