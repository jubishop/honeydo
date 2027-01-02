---
status: current
---

# Product brief

Honeydo is a native iPhone app for the two people of one household. Each has a
task list, and both can do anything on either one, such as assign the other a
task. Its users are the owner and the second household member, and it has no
plan to go public. The [architecture](architecture.md) records how it is built,
the [sync design](sync-design.md) how these decisions work across two phones and
the server, and
[jubishop/honeydo#1](https://github.com/jubishop/honeydo/issues/1) tracks the
first version, v1.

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
someone a task puts it straight on their list, marked with who assigned it. A
task assigned back moves to the other list, marked as from whoever sent it back.
Deleting or assigning back a task doesn't by itself notify whoever assigned it
(agent).

**Rejected:** assigned tasks waiting to be accepted, and keeping someone from
deleting a task assigned to them, which the agent recommended so that one can't
vanish unnoticed.

### The other list behind the title — 2026-12-27

**Decision:** The top of the screen names only the list that shows, "My List" or,
for the other person's, "Her List" on the owner's phone and "His List" on the
second person's (2026-12-28). A tap on that title opens a menu of the two, with a
check on the one that shows. It sits in the exact middle of the bar, with only
Settings on its left and New Task on its right (2027-01-01). Settings stays one tap
away, on the gear. Everywhere else keeps the name, such as "Sam's" in the task
form's List menu.

**Why:** The owner looks at their own list nearly all the time, so the other
person's shouldn't always take up the middle of the bar, as it did in a control
that showed both. The owner found a title with a name in it, "Sam's List", too long.

**Rejected:** a corner menu holding the other list and Settings, which the agent
recommended because it hides the switch further; a row for the other list at the
end of one's own; and that corner menu with every button moved to the bottom, the
only one that would have left room for more tasks. On 2026-12-28, also "Hers" and
"His" in the form's List menu, which the agent recommended so that both menus
speak the same way.

### Either person can change any task — 2026-12-26

**Decision:** Either person can do anything to any task they can see, whoever
added or assigned it: complete it, put it back, edit, delete, or drag it, or move
it to either list. Hiding a
[private task](#private-tasks--2026-12-25) on one's own list is the only thing
that the other person can't do too. Completed says who did a task, such as "Done
by Sam", when that wasn't the person whose list it is on, and nobody is notified
of that.

The rest is the agent's:

- **Moving a task onto one's own list** makes it one's own, with nobody shown as
  assigning it. It goes on top, and its notifications stay as the form shows
  them, now for its new person.
- **Moving a task to the other person's list** assigns it, whoever's it was.
- **One's own completion** of a task on one's own list has no mark, and one on the
  other list says "Done by you". Nobody is named for a task that a build from
  before this completed.

**Why:** The owner calls Honeydo an app built on trust and collaboration, and
wants that to hold for every task.

**Reverses** what was decided on 2026-12-25: that each person manages only their
own list, so the other's own tasks could only be read, a task assigned to the
other person could be edited or withdrawn but not completed, and only its own
person arranged a list. That decision had rejected either person changing
anything on both lists.

### Deleted tasks wait 30 days — 2026-12-26

**Decision:** A deleted task waits 30 days in a collapsed Recently Deleted group,
under Completed on its list, where either person can put it back. The group shows
only when it isn't empty. Every way of deleting a task asks first.

The rest is the agent's:

- **Each task** says how many days are left, with the latest deleted first. It
  names who deleted it, such as "Deleted by Sam", when that wasn't the person
  whose list it is on, as Completed does. Nobody is named for a task that a build
  from before this deleted.
- **An arrow puts it back** where it was, on the list, in Upcoming, Someday, or
  Completed, with everything it held. Beside
  [permanently deleting it](#permanently-deleting-a-task--2026-12-29), nothing else
  can be done to a deleted task, such as opening it.
- **After 30 days** it leaves the group for good, and a week later it is really deleted,
  from both phones and the server, with its photo (2026-12-30). The week is for a put
  back from a phone that had no connection. Nobody is told. A repeating project's
  history still lists such a task, unlike one that someone
  [permanently deleted](#permanently-deleting-a-task--2026-12-29).
- **Its reminders** come back with it, but only for times still ahead, as when a
  completed task is put back.
- **A deleted private task** shows only to its own person.
- **The question** is the same on both lists, from a swipe, the form, and
  VoiceOver. It names the task and says that either person can put it back for 30
  days, or for a private one, that its own person can.
- **For a repeating task,** the question also says that no more will come. The
  whole task goes, [with its history](#skip-and-delete--2026-12-28), and comes back
  with it.
- **For a task that others schedule,** it says that another still comes, or names the
  [templates](#a-task-that-schedules-another--2026-12-28) that go with it
  (2026-12-28).

**Why:** Deleting was silent and for good, and a swipe did it without asking, so a
slip could remove the other person's task without them ever knowing. This guards
against slips without limiting anyone. Really deleting the task afterward reverses the
agent's choice to keep it hidden for good, which only spared a phone that was off
meanwhile from sending it again. The server now refuses that, so nothing is kept that
nobody can reach.

### Permanently deleting a task — 2026-12-29

**Decision:** Either person can permanently delete any task that they see in
[Recently Deleted](#deleted-tasks-wait-30-days--2026-12-26), whoever deleted it and
whichever list it was on. A swipe offers Delete, which asks once more. Then the task
is really deleted: it leaves every screen and history, and its record and photo leave
both phones and the server, which keeps only that its ID is gone. It goes one task at
a time.

The rest is the agent's:

- **The question** is titled "Permanently delete" and the task's name, and says
  "Neither of you can put it back." or for a private task, "You can't put it back." It
  also says how many of a project's tasks go with it, or how many other times that a
  task was done.
- **It takes what putting it back would bring back,** so a project goes with the tasks
  that were deleted along with it. One that the other person moved out or added
  meanwhile stays, and shows on its own list.
- **A repeating project's history** no longer lists the task, nor its items. A turn that
  lists its tasks from before 2026-12-30 goes by the task's title, unless two of the
  project's tasks share that.
- **What another task schedules** still comes. Its
  [template](#a-task-that-schedules-another--2026-12-28) stays while anything can still
  call for it.
- **Offline,** the task leaves the phone at once, and the rest when that syncs. If the
  other person's put back reaches the server first, the task stays, and comes back to
  the phone that permanently deleted it. Whatever reaches the server later is dropped.
- **Nobody is told,** and nothing says that it was done. Backups keep the task until they
  expire.

**Why:** The owner wanted a way to really be rid of a task. One that nobody will want
again has no reason to be kept.

**Reverses** the agent's decision that a deleted task can't be deleted sooner than its 30
days.

**Rejected:** Delete Permanently in the question that every delete asks, which would put a
slip that can't be undone one tap away; hiding the task and keeping its record, with its
contents or without; and for now, a Delete All button for the group.

### Order of a list — 2027-01-01

**Decision:** Each list is in the order that
[either person](#either-person-can-change-any-task--2026-12-26) gives it, by
dragging any task anywhere. Nothing else arranges it.
[Upcoming](#start-dates-and-upcoming--2026-12-26) keeps a fixed order, with the
soonest start first.

The rest is the agent's:

- A new task, or one moved from the other list, goes on top.
- A due date, or a change to one, moves nothing.
- Both people see the same order.
- Completed and Recently Deleted have fixed orders too, the latest first.
- [Someday](#someday--2026-12-31) has an order of its own, which only dragging
  changes (2026-12-31).

**Why:** The owner arranges a list by dragging and doesn't need a button for it.
With two buttons on the right of the bar and one on the left, larger text pushed
[the title](#the-other-list-behind-the-title--2026-12-27) off center.

**Reverses** part of what was decided on 2026-12-25: that a button in the toolbar puts
the tasks with due dates on top, as a starting point to rearrange from, and that
Honeydo shouldn't go without one. Tasks that it had arranged stay where they are
(agent).

**Rejected:** any other control in the button's place, and a list that always keeps
itself in order of due date, in whole or in part (2026-12-25).

### What a task holds — 2026-12-25

**Decision:** A task has a title, and optionally a
[note](#links-in-a-note--2026-12-27), a
[start date](#start-dates-and-upcoming--2026-12-26) and a due date, each with or
without a time, a [repeat](#repeating-tasks--2026-12-26),
[notifications](#notifications-chosen-task-by-task--2026-12-25), a photo, and a
[checklist](#checklists--2026-12-26). It shows who assigned it when the other
person did.
A task holds one photo, uncropped (agent). Completed tasks leave the list for a
collapsed Completed group, where they can be put back (agent), and which says
[who did one](#either-person-can-change-any-task--2026-12-26). A due time is one
moment for both people, and each phone goes by
[its own time zone](sync-design.md#dates-and-times--2026-12-25) for what is due
today (agent).

**Why:** The owner chose photos and [private tasks](#private-tasks--2026-12-25)
from the extras the agent offered, and left out groups or tags. Repeating tasks,
which the agent had recommended, waited until the owner asked for them on
2026-12-26, and [projects](#projects--2026-12-27) until 2026-12-27.

### Links in a note — 2026-12-27

**Decision:** Tapping a link in a task's note opens it. Tapping anywhere else in
the note edits it.

The rest is the agent's:

- **A link** is a web address, with or without `https://`, or an email address. The
  note stays plain text, with no Markdown and no other text standing for a link.
- **While the note is being edited,** it is all text, and links work again once
  editing ends.
- **Only the note** has links, not titles or checklist items.
- **Opening one** leaves the form as it was, unsaved changes included.

**Why:** The owner wants links to work as they do in Things. Before, following one
meant copying it out.

### Checklists — 2026-12-26

**Decision:** Any task can hold a checklist, items to check off one by one inside
the task. A task without items looks and works as if there were no checklists.

- **On the list,** a task with items shows how many are done, such as "2 of 5".
  Tapping that unfolds the items, to check off right there.
- **In the open task** they can be checked off too.
- **Checking off the last item** leaves the task open, at "5 of 5". Someone checks
  off the task itself.
- **Both people** can check off, write, reorder, and remove the items of any task
  they can see, as they can
  [change anything else on it](#either-person-can-change-any-task--2026-12-26).
- **A missed turn** of a [repeating task](#repeating-tasks--2026-12-26) that moves
  to its new date starts there with nothing checked, and doesn't count as done
  (2026-12-27).

The rest is the agent's. For the items:

- **An item** has text of up to 200 characters and a check, and nothing else, such
  as a date or a photo. A task holds up to 100.
- **Their order** is the one given in the form. A checked item stays in its place,
  dimmed.
- **Each task starts folded.** Unfolding one shows only on that phone, and works
  the same in Upcoming and Completed.
- **Completing a task** with items left asks nothing. That and putting it back
  leave the checks as they are.

In the form:

- **A check counts at once,** as on the list, so closing without saving keeps it.
  One on an item that isn't saved yet is saved with it, and everything else waits
  for the checkmark.
- **Return** starts the next item, or ends typing in an empty one. Pasting several
  lines makes an item of each that there is room for.
- **An empty item** isn't saved, and one whose text was cleared is removed.
- **Saving** writes only what changed, so it never undoes a check that the other
  person made meanwhile.

With the rest of the app:

- **The checklist goes along** wherever its task goes, checks included, and stays
  hidden with a [private task](#private-tasks--2026-12-25).
- **Notifications and the badge** ignore items.
- **For a [repeating task](#repeating-tasks--2026-12-26),** checking it off or
  skipping a turn unchecks every item for the next one, and putting it back
  brings the checks back, unless another turn has taken over since. "Keep it
  overdue" and "Do every one" keep the checks of a missed turn, which is still to
  do. Items checked before their turn starts stay checked for it. What was checked
  off each time is in the [history](#repeating-tasks--2026-12-26), and Completed
  shows no checklist for the last time.

**Why:** Some tasks have parts worth tracking, such as packing for a trip, that
don't each belong on the list. A daily routine that nobody checked off should be a
fresh one the next morning.

**Rejected:** marking a missed turn done when its day ends, always or only if an
item was checked, since the history could then no longer tell which turns were
really done.

### Start dates and Upcoming — 2026-12-26

**Decision:** Any task can have a start date, with or without a time. While its
start is still ahead, the task waits in a collapsed Upcoming group, and it comes
onto the list when the start arrives. A task with no start date is on the list,
however far off its due date is, unless it is in [Someday](#someday--2026-12-31).

The rest is the agent's:

- **The group** sits right below the open tasks on both lists, with the soonest
  start first, and nothing in it can be dragged. Each task says when it starts
  instead of when it is due, and can be opened, edited, completed, or deleted as on
  the list. [Templates](#a-task-that-schedules-another--2026-12-28)
  wait there too (2026-12-28).
- **Coming onto the list,** a task goes on top, as a new one does.
- **A date** starts at midnight where the phone is, and a time is one moment for
  both people, as for due dates.
- **The form** allows no start after the due date.
- **Assigning** a task whose start is ahead puts it in the other person's
  Upcoming, and "Right now" still notifies them at once.
- **The badge** still counts by due date alone.

**Why:** A task nobody can act on yet shouldn't sit among today's.

### Someday — 2026-12-31

**Decision:** A task with no plan yet can wait in Someday, a collapsed group
between Upcoming and Completed on both lists, until someone moves it out.

- **It has no dates:** no start date, due date, repeat, or timed notifications, so
  the badge never counts it.
- **The form** has a Starts menu of Now, On a Date, and Someday, in place of a
  switch for the start date.
- **A swipe right** puts a task on the list into Someday, and one in Someday back
  onto the list. A swipe left still offers Delete and Skip.

The rest is the agent's:

- **The group** shows only while something is in it, with its count.
- **Its order** is by dragging, by either person. A task that goes in goes on top,
  and so does one that comes out onto the list.
- **Its tasks** can be opened, edited, completed, deleted, hidden, and assigned as
  on the list. One put back from Completed or Recently Deleted returns to Someday.
- **A project** can go in, with all its tasks, and the form's List menu still offers
  it. A task in a project can't go in by itself, nor can a
  [template](#a-task-that-schedules-another--2026-12-28).
- **Assigning** one puts it in the other person's Someday, and "Right now" and "When
  it's done" work as for any task.
- **Starts** is at Now for a new task, which means no start date. On a Date shows the
  rows for that date.
- **Picking Someday** hides the due date, Repeat, and timed notifications. Picking
  another choice before saving brings them back, and saving removes them. The times
  that a repeating task was done stay in its history. The form says first when that
  ends a template, as when a pick changes.
- **The swipe into Someday** is offered only for a task that loses nothing by it: one
  with no date, repeat, or timed notification, and no other task that it schedules.
- **VoiceOver** offers both as actions of the row, "Move to Someday" and "Move to
  List".
- **A date wins** over Someday when the two people change a task at once, as the
  [sync design](sync-design.md#someday--2026-12-31) says.

**Why:** Ideas with no date, such as a treehouse to build, would otherwise crowd the
list or be forgotten.

### Repeating tasks — 2026-12-26

**Decision:** A task can repeat in one of two ways, every 1 or more days, weeks,
months, or years. More than a year apart works, such as every 3 years.

| Repeat | The next one is due | Example |
| --- | --- | --- |
| On a schedule | On the schedule's next date, whenever the last one was done | Trash every Tuesday |
| After it's done | That long after the last one was checked off, unless it [schedules another task](#a-task-that-schedules-another--2026-12-28) | Trim the trees 3 years after the last time |

- **A schedule picks its days,** one or more of them: weekdays for weeks, days of
  the month for months, the last day included, and dates of the year for years.
- **The repeat sets the due date,** and a start date keeps its distance ahead of
  it. So trees due in 3 years come out of Upcoming two weeks before. With no
  start date, the task stays on the list, however far off its next due date is.
- **Checking it off** moves the task to its next dates and adds to its history.
  Completed shows only the last time it was done, and the task's details say how
  many times it was, and when.
- **The history lists the checklist** as it was each time, the items checked off
  and those that weren't (2026-12-27).
- **A turn that made way** for the next with something checked is in the history as
  not finished, such as "2 of 4 · Not finished", and doesn't add to the times done.
  One with nothing checked isn't listed (2026-12-27).
- **[Skip](#skip-and-delete--2026-12-28)** passes over a turn that wasn't done
  (2026-12-28).
- **If one is missed** is an option on each scheduled task. On Tuesday, December
  29, for trash that wasn't done on December 22:

| Choice | The list shows | Checking it off |
| --- | --- | --- |
| Keep it overdue (the default) | One task, overdue since Dec 22 | Goes to Jan 5, past every missed date |
| Move to the new date | One task, due today | Goes to Jan 5 |
| Do every one | One task, overdue since Dec 22, with "2 to do" | Takes off the oldest, so Dec 29's is left |

The rest is the agent's. For the dates:

- **A repeating task needs a date.** Turning on Repeat with neither date set turns
  on the due date. With only a start date, the repeat sets that instead.
- **The next scheduled date** comes after both the current one and the day the
  task is checked off, so doing it early or late never brings it back the same
  day. "Do every one" goes to the very next date, even one that has passed.
- **After it's done** counts from the day it is checked off, and keeps the due
  time.
- **A day a month lacks** falls on its last day, once, and February 29 on the 28th
  in other years.
- **Every 2 or more** weeks, months, or years counts from the current turn's, and
  does all of the picked days in one before moving on. Weeks begin on Sunday.
- **Picking days** in the form moves the date to the first picked day on or after
  it. Changing the date later moves only that turn, as for a holiday.
- **A moved turn** still counts as the one of the day it was moved from, and the
  next comes after that day too. So trash moved from Tuesday to Monday isn't due
  again that Tuesday, and a task due every 2 weeks on Friday, moved to the Monday
  after, is next due 2 weeks from the Friday. But a schedule set or changed in the
  same edit begins at the chosen date, if that is one of its days.
- **What changes along with the day** is for that turn alone too: a due time, a
  start, or "First" reminder that is set, changed, or removed in the same edit.
  Later turns keep the usual ones. So trash that starts on Sunday and reminds on
  Monday at noon still does so the week after its Tuesday was moved to Monday.
- **What changes on its own,** with the day left alone, carries over to later
  turns: its new time, and if its day changed, its new distance from the date.
- **Clock times hold:** the rule keeps the time zone it was set in, and its dates
  are worked out there, so 5:00 PM stays 5:00 PM when the clocks change.

For missed turns:

- **Move to the new date** happens when the next turn starts, or on the day it is
  due if it has no start date. If it starts before the missed one is due, the
  task moves once the day that one is due is over. Its
  [checklist](#checklists--2026-12-26) then starts unchecked.
- **Notifications** come once for each turn, and "First" keeps its distance from
  the date. With "Keep it overdue", the dates that pass meanwhile notify nobody.
  With the other two, each one does. With
  ["Until it's done"](#reminders-until-a-task-is-done--2027-01-01), each turn
  starts its own, which end once it is done, skipped, or makes way for the next.
  Only one runs at a time, so with "Do every one", the latest turn's takes over
  (agent, 2027-01-01). Done on one that comes before its turn's day passes over a
  missed turn too, except with "Do every one".
- **The badge** counts a repeating task once, however many are to do.

For completing:

- **"When it's done"** tells the assigner each time the other person does it.
- **Who did it** shows in Completed for the last time alone, and the history
  doesn't say.
- **An entry of the history** with items shows its day, its time, and its count,
  such as "3 of 4", and a tap unfolds them. One that wasn't finished shows the day
  of its turn and no time. The items read as they did then, whatever is reworded,
  moved, or removed later. Entries from before 2026-12-27, and those of a task
  without a checklist, have only the day and time.
- **On the list,** a task with no start date keeps its place when checked off. One
  whose start is still ahead goes to Upcoming, and returns on top.
- **Putting it back** from Completed undoes the last completion: it takes the time
  and its items out of the history and restores the dates the task had and the
  checks on its [checklist](#checklists--2026-12-26). The app remembers those of
  the last ten times.
- **Turning Repeat off** leaves an ordinary task with its history. Assigning a
  task, or assigning it back, takes the repeat and the history along.
- **The history** shows to whoever can see the task.

**Why:** v1 left repeating tasks out, and the owner then asked for them.

**Rejected:** a new task for each turn, which would leave an assigner's edit on
the finished one, and bring back a task they deleted while it was being checked
off (agent).

### Skip and Delete — 2026-12-28

**Decision:** A task that has a next one, whichever way it repeats, has Skip,
which goes on to that one without doing this one and leaves nothing in the
history. A one-time task has nothing to skip to, so it has no Skip. Delete always
removes the whole task, with its history and all that would have come from it, and
it can be [put back](#deleted-tasks-wait-30-days--2026-12-26).

The rest is the agent's:

- **Skip is beside Delete** when a row is swiped, above it in the form, and a
  VoiceOver action of the row, on both lists and in Upcoming. A repeating project
  has it too. What is completed or deleted, and a task in a project, doesn't, and a
  notification keeps only its own buttons.
- **It asks first,** and says when the next one comes, such as "The next one is due
  Tue, Jan 5." A slip in a swipe could otherwise pass over a turn that nothing
  brings back.
- **Only the turn it asked about** is skipped. If the other person does or skips that
  one before the answer, the task stays on the next (2026-12-29).
- **In the form,** skipping saves none of the changes made there, and the question
  says so (2026-12-29).
- **Skipping early** passes over the turn too. For a task that repeats after it's
  done, the wait counts from the day it is skipped, or from the task's own date if
  that is still ahead. So one that starts on January 4 and waits 3 days, skipped on
  January 1, next starts on January 7.
- **Otherwise it moves the task on** as checking it off would. What was checked off
  is cleared for the next turn, and "Do every one" takes off the oldest. The
  assigner isn't told.

**Why:** The only way to pass over a turn was to delete "This One". The owner wanted
a Skip for that, and for Delete to just delete the task.

**Rejected:** Skip on every task, which the owner first asked for, and keeping "This
One" beside it, which would do the same thing twice.

**Reverses** what was decided on 2026-12-26: that there is no separate Skip, and that
deleting a repeating task asks "This One" or "All".

### A task that schedules another — 2026-12-28

**Decision:** "After it's done" has a Schedule row, which says what checking the task
off schedules: "This task", as [before](#repeating-tasks--2026-12-26), or any other one.
So two chores can take turns, such as the bathroom 3 days after the kitchen, and the
kitchen 3 days after the bathroom.

- **Picking another task** makes a **template** of it, and moves nothing on the list.
  Each check-off makes a new **entry** from the template, an ordinary task, beside any
  that is still to do.
- **The new entry starts** that long after the day of the check-off, and is due as long
  after its start as the template says. One with only a due date is due that long after
  the check-off instead, and so is on the list at once.
- **They share nothing.** What someone does to an entry leaves its template as it is,
  and an edit of the template changes only the entries made from then on. What each
  schedules is its own too, so a circle takes a pick in the kitchen and one in the
  bathroom's template.
- **A template waits in Upcoming** for as long as it could still come up, whatever
  entries there are, and Upcoming goes in the order things come.
- **It lasts** while some entry that is neither completed nor deleted leads to it, through
  a chain or a circle of any length.
- **Deleting an entry** only deletes it, and schedules nothing.
  [Skip](#skip-and-delete--2026-12-28) makes the entry that checking it off would, with
  nothing in the history.

The rest is the agent's. For picking:

- **The list to pick from** has both people's tasks, completed ones and projects
  included, and a search. A task in a project has no dates, so it isn't there. Each row
  says when the task starts or is due, or that it is in
  [Someday](#someday--2026-12-31) or completed, and how its note begins.
- **A title never says which task is which.** The entries of one task are those made from
  its template, and the task that this was made from, whatever each is called by now. A
  task is in the list once, and never in its own.
- **A task that has a template** gets no other, so several can schedule the same one, and
  its row has the template's title. Otherwise the template is a copy of the task, with
  nothing checked: of the entry still to do that was made last, or with none to do, of
  the last one made. One that ended is made anew, and its history goes on.
- **A pick needs no date.** Removing the task's dates leaves it, and if turning on Repeat
  turned on the due date too, picking another task turns that off again.
- **The words beneath the row** say when the next one comes, and where the chain ends,
  such as "Nothing comes after Clean the bathroom.", or that "They go around." Two
  entries that pick each other aren't a circle, since the templates pick nothing.

For templates:

- **In Upcoming,** one has a dashed circle that does nothing, and says what it comes
  after, such as "3 days after Clean the kitchen", or "Due 3 days after" with only a due
  date. It has a row for each thing that schedules it, except those that would read the
  same.
- **Its place** goes by the soonest day it could come: as if each entry that leads to it
  were checked off today, or on the day it starts if that is still ahead, and each one
  after it on the day it comes. One with only a due date comes on the day of the
  check-off. On one day, a task comes before the templates, and of those, the one that is
  the fewest check-offs away.
- **Its form** has what a task's has, with its dates counted from "That day", on which
  the wait ends. It starts that day, or with no start is due then, so it always has one
  of the two. "First" keeps its distance from that day, and clock times hold. Made from a
  task with no dates, it starts on that day, and so does "First" (2027-01-01).
- **What it doesn't have:** Delete, Skip, a schedule, "This task", or a project to go
  into. One made from a task that repeats by itself leaves that out, as the form says
  before saving.
- **A row of its form** for each entry and template that schedules it opens that, to
  change its pick. With changes yet to be saved, the form asks before it closes.
- **Nothing in it can be checked off,** its checklist and a project's tasks included. It
  notifies nobody and isn't in the badge. A project's opens as a project does, to change
  its tasks. One deleted from it is in Recently Deleted while the template lasts.
- **Before one ends,** because someone deletes the last entry that leads to it, changes
  its pick, or puts it into a project or Someday, the question or the form names it, such
  as "The template for Clean the bathroom goes with it."

For entries:

- **One that comes again,** since its template lasts, has the repeat symbol, and a Comes
  Again row in its form that says after what and opens the template. So of two tasks with
  the same title, the picked one can be told. A task that only schedules another has
  neither.
- **Completed** shows only the last entry done of each task, and History, on the form of
  each entry and of the template, lists every time.
- **Deleting the one in Completed** takes every one that was done along, which the
  question says, and putting it back brings them all back.
- **Putting one back** from Completed takes away the entry that checking it off made,
  unless someone did, skipped, or changed that since, or hid it while this one had to
  stay visible.
- **A skipped one** is in Recently Deleted, which says "Skipped", and putting it back
  does the same. Its wait counts from the day it was skipped, or from its own date if
  that is still ahead. One that schedules nothing has no Skip.

For private tasks:

- **A chain is private as a whole.** Only private tasks are offered to a private one, and
  only visible ones to a visible one. Hiding or showing one does the same to all that
  picks link it to, as the form says before saving. None can be hidden while one of them
  can't be, such as one on the other person's list. A task that was just picked is no part
  of it yet, so the form saves only once both are private or both visible.

**Why:** The owner has two routines that alternate with a few days between them, and a
repeat could only bring back the task that was checked off. A visible task that
schedules a private one would tell the other person of it.

**Rejected** by the owner: setting the due date, with the start ahead of it, which could
have the entry start before the check-off. And what the agent recommended: carrying an
entry's edits over to its template; showing nothing in Upcoming until the entry is made;
and having Delete schedule the next one, so that a circle goes on.

**Not part of it:** scheduling several tasks at once, with no days between, or from "On a
schedule".

### Projects — 2026-12-27

**Decision:** A list can hold projects, such as a trip or a room to paint, each
with tasks of its own.

- **A project opens on its own screen,** and is separate from a
  [checklist](#checklists--2026-12-26), which any task in it can have too.
- **A task in a project** has no dates and doesn't repeat. The project can do both.
- **A project belongs to one person's list,** with every task in it.
- **A task can go** into a project, out of it, or from one to another, on either
  list. One that goes into the other person's project is assigned to them.
- **A new project** starts from a Task / Project switch at the top of the form for a
  new task.
- **A project has no headings** among its tasks.

The rest is the agent's. For what each holds:

- **A project** has what a task has, such as a note, a photo, and notifications,
  but tasks in place of a checklist, and never another project. It holds up to 200
  tasks.
- **A task in a project** has a title, a note, a checklist, and a photo. It is
  private exactly when its project is.
- **A task doesn't become a project.** Someone adds the project and moves tasks
  into it.

On the list and the project's screen:

- **The project's row** shows how many of its tasks are done, such as "1 of 3", and
  a tap opens it. Its tasks show only there, below a row that opens the project's
  form.
- **A new task,** or one moved in, goes at the end, and a drag moves it anywhere. A
  completed one stays in its place, dimmed.
- **Completing the last task** leaves the project open. Completing a project with
  tasks left asks nothing and leaves them as they are, and nothing can be added to
  it until it is put back.
- **The badge** counts a project once, by its own due date.

For moving:

- **The form's List menu** has both lists, each with its projects beneath. A task
  moved out onto a list goes on top.
- **Going into a project** removes the task's dates, repeat, and timed
  notifications. The form hides those once a project is picked, and picking a list
  again before saving brings them back. The times that a repeating task was done
  stay in its history.
- **A task put into the other person's project** is marked as from whoever put it
  there, and offers "Right now" and "When it's done". One put into the project's
  [template](#a-task-that-schedules-another--2026-12-28) offers only the latter, for the
  entries made from then on.
- **Moving a project** to the other list assigns it with all its tasks, which
  notify nobody of their own.
- **A private project** isn't offered for a task that the other person assigned, and
  a project that holds one can't be made private. A private task that goes into a
  project the other person sees becomes visible, which the form says first.

For a [repeating](#repeating-tasks--2026-12-26) project:

- **Each turn** starts with every task and checklist item in it unchecked, and
  putting the last one back brings the checks back.
- **The history** has the tasks of each turn, checked off or not, with their items
  beneath. A turn that nobody finished is there if anything in it was checked off.
  They read as they did then, whatever is renamed, moved out, or deleted later, but
  leave out a task that was
  [permanently deleted](#permanently-deleting-a-task--2026-12-29).

For deleting:

- **A project goes with its tasks,** which the question says, and putting it back
  brings them back.
- **One task of a project** goes to Recently Deleted, which names its project. It
  goes back there, or onto the list once the project is gone.

**Why:** Some work has more parts than a checklist suits, with notes, photos, and
steps of their own, and would crowd the list.

### Private tasks — 2026-12-25

**Decision:** Someone can mark a task on their own list private, which hides it
from the other person, such as a gift to buy. An assigned task can't be private,
even for the person it is assigned to, and a private task sends the other
person's phone nothing, not even that it exists (agent). A task that someone
moves to their own list is their own, so they can hide it from then on (agent).
Tasks that [schedule each other](#a-task-that-schedules-another--2026-12-28) are hidden
or shown together (agent, 2026-12-28).

**Why:** Everything else is visible to both, and either person can
[change it](#either-person-can-change-any-task--2026-12-26).

### Notifications chosen task by task — 2026-12-25

**Decision:** Each task says when it notifies, with its own switches. Whoever
adds or assigns the task sets them:

| Switch | Notifies | Starts |
| --- | --- | --- |
| When it starts (2026-12-26) | The person whose list it is on, at the start time | Off |
| When it's due | The same person, at the due time | On once a due time is set |
| Until it's done (2027-01-01) | The same person, [again and again](#reminders-until-a-task-is-done--2027-01-01) after the last of those | Off |
| Right now, only when assigning | The person it is assigned to | Off |
| When it's done, only when assigning | Whoever assigned it, once the other person completes it | Off |

A task can use any of them, all, or none. A date without a time never notifies
by itself. Unless it is to go on until the task is done, each notification comes
once. It has buttons to mark the task done or snooze it, and an unfinished task
then shows as overdue in the app.

The rest is the agent's:

- Snoozing repeats the notification in an hour or at 8:00 AM the next day (the
  owner chose 8:00), and doesn't change the due date.
- Completing or deleting a task cancels its notifications until it is put back,
  and assigning it back clears them. One moved to one's own list keeps them, as
  its form shows.
- "Right now" and "When it's done" have no snooze.

**Why:** The owner wants to assign a task without interrupting the other person
at that moment, and to control when they hear of it.

**Rejected:** always notifying whoever assigned a task when it is done, and a set
morning time for tasks with only a due date. Notifying every day until a task is
done was too, until 2027-01-01, when it became a choice for each task.

### Reminders until a task is done — 2027-01-01

**Decision:** A task can keep reminding the person whose list it is on, such as
every 2 hours or every day, until someone marks it done. "Until it's done" turns
that on, and takes the place of "At another time", a single reminder at a chosen
date and time.

- **One switch for every timed reminder:** each one that is on comes once, and the
  last of them keeps coming back.
- **"First"** asks when to begin, and shows only while "When it starts" and "When
  it's due" are both off. So it works on a task with no dates.
- **"Remind every"** opens the same wheel as "After it's done" under
  [Repeat](#repeating-tasks--2026-12-26), a number and a unit. It has hours too,
  which Repeat doesn't, so the shortest interval is 1 hour.
- **Overnight,** an interval under a day pauses from 10:00 PM to 8:00 AM.

The rest is the agent's. In the form:

- It starts at 1 day, and "First" at the next hour.
- The words beneath say what will come, such as "Reminds Sam on Saturday at 9:00 AM,
  when it's due, then every 2 hours until it's done." They name the pause only for an
  interval that has one.
- A task in a [project](#projects--2026-12-27) or [Someday](#someday--2026-12-31) has no
  timed reminders, and so not this one. Going into either removes it with the others.

When they come:

- **The pause** is that of the time zone where the person's phone is. It holds back only
  the repeats, so the first reminder and the end of a snooze come at their own time. One
  that it holds back comes at 8:00 AM, and the interval counts on from there.
- **Days, weeks, months, and years** keep their clock time when the clocks change, in the
  time zone where the interval was set.
- **Turned on late,** as for an overdue task, it goes on from the next time that the
  interval gives.
- **Snoozing** holds the repeats until the snooze ends. An interval in hours then counts
  from there, and any other returns to its usual times.
- **It stops** once the task is completed, skipped, or deleted, or either person turns it
  off. A task that is put back goes on from the next time still ahead.
- **After an outage,** only the latest reminder that was missed comes, not each.

On the phone:

- **A new one replaces the last** on the lock screen, with sound, so they never pile up. It
  has the same buttons.
- **A repeat says "Overdue"** once the task's due time has passed, and "Reminder" before
  that or with none.
- **The badge** doesn't change, since it counts what is due.

**Why:** The owner wants someone to go on hearing of a task until it is done, chosen for
each task and off at first. No task used "At another time", and a start time with "When it
starts" mostly covers a reminder ahead of the due time.

**Rejected:**

- **Repeating only the reminder at a chosen time,** which the owner suggested first.
- **A repeating reminder apart from the others.**
- **Needing a start or due time.**
- **Minutes,** and a short menu of set intervals, which the agent recommended.
- **Going on all night,** which the agent recommended so that a late-evening reminder could
  repeat.

### A badge for what is due — 2026-12-25

**Decision:** The app icon shows how many tasks on the person's own list are due
today or overdue. One due later doesn't count, nor does one with no due date, even
after its start date (2026-12-31), and so nothing in
[Someday](#someday--2026-12-31).

**Why:** The owner chose it over leaving out every extra, as the agent
recommended.

### Works offline — 2026-12-25

**Decision:** Each phone keeps its own copy of the tasks it may see. Edits apply
at once and sync when connected.

**Why:** The owner chose Groceries' approach, which works without signal.

### Core only in v1 — 2026-12-25

**Decision:** v1 has no groups or tags, Siri, or widgets, nor other extensions
(agent). Each can become its own issue later, as
[repeating tasks](#repeating-tasks--2026-12-26) and
[projects](#projects--2026-12-27) did.

**Why:** The core lists ship first, and use shows what is missing.

## Non-goals

An App Store release, sign-in, more than two people, iPad, a web client, and
Android.
