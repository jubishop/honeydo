---
status: current
---

# Product brief

Honeydo is a native iPhone app for the two people of one household. Each
manages their own task list, sees the other's, and can assign the other tasks.
Its users are the owner and the second household member, and it has no plan to
go public. The [architecture](architecture.md) records how it is built, the
[sync design](sync-design.md) how these decisions work across two phones and the
server, and [jubishop/honeydo#1](https://github.com/jubishop/honeydo/issues/1)
tracks the first version, v1.

The owner made every decision below on the date in its heading, except those
marked as the agent's, which fill in what the owner's leave open.

## Accepted decisions

### iPhone app on TestFlight — 2026-12-25

**Decision:** Honeydo is a native iPhone app, portrait only. It ships through
an internal TestFlight group (agent).

**Why:** One layout is quicker to build and test, and iPad can follow later. An
internal group gets each build with no Beta App Review, as
[Groceries](https://github.com/jubishop/groceries)'s does.

**Rejected:** using shared lists in Apple Reminders instead. The agent pointed
out that they cover most of this; the owner wants an app of their own.

### Two people, picked at first launch — 2026-12-25

**Decision:** The server knows exactly two people. At first launch, someone
picks which of them they are, and after reinstalling the app they pick again and
get their tasks back. There is no password or sign-in. Settings can
[change the pick](sync-design.md#people-and-phones--2026-12-25) later, to correct
a wrong one (agent).

**Why:** Tasks belong to a person, so a reinstall can't make a new one, as it
does in Groceries. The accepted cost is that
[private tasks](#private-tasks--2026-12-25) rely on neither person picking the
other's name.

**Rejected:** Sign in with Apple, which adds sign-in, sessions, and accounts for
two people.

### Each person's own list — 2026-12-25

**Decision:** Each person has one list, and both can see both lists. Assigning
someone a task puts it straight on their list, marked with who assigned it.

| Task | The person whose list it is on | The other person |
| --- | --- | --- |
| Their own | Edits, completes, deletes, or assigns it | Sees it, unless it is private |
| One the other person assigned them | Edits, completes, deletes, or assigns it back | Edits or withdraws it, but can't complete it |

Withdrawing a task deletes it (agent). A task assigned back moves to the other
list, marked as from whoever sent it back. Deleting or assigning back a task
doesn't by itself notify whoever assigned it (agent).

**Why:** Each person manages what is on their list, and what someone assigned
stays theirs to correct or withdraw. The owner calls Honeydo an app built on
trust and collaboration, so it guards against neither person.

**Rejected:** either person changing anything on both lists; assigned tasks
becoming view only for whoever assigned them; assigned tasks waiting to be
accepted; and keeping someone from deleting a task assigned to them, which the
agent recommended so that one can't vanish unnoticed.

### Order of a list — 2026-12-25

**Decision:** Each list is in the order its person gives it, by dragging any
task anywhere. A sort button in the toolbar puts the tasks with due dates on
top, and can be used again at any time.

The rest is the agent's:

- Sorting puts the soonest due first and leaves the other tasks in the order
  they had. It happens once, so a later drag or a changed date moves nothing
  else.
- A new or newly assigned task goes on top.
- Only the person whose list it is arranges it, and the other sees that order.

**Why:** The owner wants sorting to be a starting point to rearrange from,
rather than a rule.

**Rejected:** a list that always keeps itself sorted, in whole or in part, and
one with no sorting.

### What a task holds — 2026-12-25

**Decision:** A task has a title, and optionally a note, a
[start date](#start-dates-and-upcoming--2026-12-26) and a due date, each with or
without a time, [notifications](#notifications-chosen-task-by-task--2026-12-25),
and a photo. It shows who assigned it when the other person did.
A task holds one photo, uncropped (agent). Completed tasks leave the list for a
collapsed Completed group, where they can be put back (agent). A due time is one
moment for both people, and each phone goes by
[its own time zone](sync-design.md#dates-and-times--2026-12-25) for what is due
today (agent).

**Why:** The owner chose photos and [private tasks](#private-tasks--2026-12-25)
from the extras the agent offered, and left out repeating tasks, which the agent
had recommended, and groups or tags.

### Start dates and Upcoming — 2026-12-26

**Decision:** Any task can have a start date, with or without a time. While its
start is still ahead, the task waits in a collapsed Upcoming group, and it comes
onto the list when the start arrives. A task with no start date is on the list,
however far off its due date is.

The rest is the agent's:

- **The group** sits between the open tasks and Completed on both lists, with the
  soonest start first, and nothing in it can be dragged or sorted. Each task says
  when it starts instead of when it is due, and can be opened, edited, completed,
  or deleted as on the list.
- **Coming onto the list,** a task goes on top, as a new one does.
- **A date** starts at midnight where the phone is, and a time is one moment for
  both people, as for due dates.
- **The form** allows no start after the due date.
- **Assigning** a task whose start is ahead puts it in the other person's
  Upcoming, and "Right now" still notifies them at once.
- **The badge** still counts by due date alone.

**Why:** A task nobody can act on yet shouldn't sit among today's.

### Private tasks — 2026-12-25

**Decision:** Someone can mark a task on their own list private, which hides it
from the other person, such as a gift to buy. An assigned task can't be private,
even for the person it is assigned to, and a private task sends the other
person's phone nothing, not even that it exists (agent).

**Why:** Everything else on a list is visible to both, and whoever assigned a
task can still edit or withdraw it.

### Notifications chosen task by task — 2026-12-25

**Decision:** Each task says when it notifies, with its own switches. Whoever
adds or assigns the task sets them:

| Switch | Notifies | Starts |
| --- | --- | --- |
| When it starts (2026-12-26) | The person whose list it is on, at the start time | Off |
| When it's due | The same person, at the due time | On once a due time is set |
| At another time | The same person, at a date and time chosen for it | Off |
| Right now, only when assigning | The person it is assigned to | Off |
| When it's done, only when assigning | Whoever assigned it | Off |

A task can use any of them, all, or none. A date without a time never notifies
by itself. Each notification comes once, with buttons to mark the task done or
snooze it, and an unfinished task then shows as overdue in the app.

The rest is the agent's:

- "At another time" works on a task with no due date.
- Snoozing repeats the notification in an hour or at 8:00 AM the next day (the
  owner chose 8:00), and doesn't change the due date.
- Completing, deleting, or withdrawing a task cancels its notifications, and
  assigning it back clears them.
- "Right now" and "When it's done" have no snooze.

**Why:** The owner wants to assign a task without interrupting the other person
at that moment, and to control when they hear of it.

**Rejected:** always notifying whoever assigned a task when it is done;
notifying every day until a task is done; and a set morning time for tasks with
only a due date.

### A badge for what is due — 2026-12-25

**Decision:** The app icon shows how many tasks on the person's own list are due
today or overdue.

**Why:** The owner chose it over leaving out every extra, as the agent
recommended.

### Works offline — 2026-12-25

**Decision:** Each phone keeps its own copy of the tasks it may see. Edits apply
at once and sync when connected.

**Why:** The owner chose Groceries' approach, which works without signal.

### Core only in v1 — 2026-12-25

**Decision:** v1 has no repeating tasks, groups or tags, Siri, or widgets, nor
other extensions (agent). Each can become its own issue later.

**Why:** The core lists ship first, and use shows what is missing.

## Non-goals

An App Store release, sign-in, more than two people, iPad, a web client, and
Android.
