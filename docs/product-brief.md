---
status: current
---

# Product brief

Honeydo is a native iPhone app for the two people of one household. Each
manages their own task list, sees the other's, and can assign the other tasks.
Its users are the owner and the second household member, and it has no plan to
go public. The [architecture](architecture.md) records how it is to be built,
and [jubishop/honeydo#1](https://github.com/jubishop/honeydo/issues/1) tracks
the first version, v1.

The owner made every decision below on 2026-12-25, except those marked as the
agent's, which fill in what the owner's leave open.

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
get their tasks back. There is no password or sign-in.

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
| Their own | Edits, completes, and deletes it | Sees it, unless it is private |
| One the other person assigned them | Completes it, and edits or deletes it too (agent) | Edits or withdraws it, but can't complete it |

**Why:** Each person manages their own tasks, and what someone assigned stays
theirs to correct or withdraw.

**Rejected:** either person changing anything, which makes the lists nobody's
own; assigned tasks becoming view only for whoever assigned them; and assigned
tasks waiting to be accepted.

### What a task holds — 2026-12-25

**Decision:** A task has a title, and optionally a note, a due date with or
without a time, and a photo. It shows who assigned it when the other person did.
A task holds one photo, uncropped (agent). Completed tasks leave the list for a
collapsed Completed group, where they can be put back (agent).

**Why:** The owner chose photos and [private tasks](#private-tasks--2026-12-25)
from the extras the agent offered, and left out repeating tasks, which the agent
had recommended, and groups or tags.

### Private tasks — 2026-12-25

**Decision:** Someone can mark a task on their own list private, which hides it
from the other person, such as a gift to buy. A task assigned to the other
person can't be private, and a private task sends the other person's phone
nothing, not even that it exists (agent).

**Why:** Everything else on a list is visible to both.

### Notifications at a task's own time — 2026-12-25

**Decision:** A task's due date or time notifies the person whose list it is on,
when it comes. Assigning a task sends no notification by itself, so whoever
assigns it controls when the other person hears of it by the due date or time
they set. An option while assigning, off by default, also notifies the other
person right away.

The rest is the agent's:

- A due date without a time notifies at 9:00 AM that day.
- Completing, deleting, or withdrawing a task cancels its notification, and
  changing its due date or time moves it.
- Nothing else notifies, such as the other person completing a task.

**Why:** The owner wants to assign a task without interrupting the other person
at that moment.

### Works offline — 2026-12-25

**Decision:** Each phone keeps its own copy of the tasks it may see. Edits apply
at once and sync when connected.

**Why:** The owner chose Groceries' approach, which works without signal.

### Core only in v1 — 2026-12-25

**Decision:** v1 has no repeating tasks and no groups or tags (owner), and no
Siri, widgets, or extensions (agent). Each can become its own issue later.

**Why:** The core lists ship first, and use shows what is missing.

## Non-goals

An App Store release, sign-in, more than two people, iPad, a web client, and
Android.
