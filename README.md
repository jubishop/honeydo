# Honeydo

A native iPhone app where the two people of one household each keep their own
task list, see each other's, and assign each other tasks. Each phone keeps a
copy and works offline, and edits sync through a small Swift server.

Honeydo is a private app, made for one household, so there is nothing to
download. But anyone with an agent could repurpose it to
[run their own](#run-your-own), from this source, on their own private server.
[Its page on Artisanal Software](https://artisanalsoftware.com/honeydo) explains
the whole app, with more pictures.

<p align="center">
  <img src="docs/screenshots/my-list.png" width="24%" alt="Your own list, with a photo, a project, a repeating task, an overdue task, and a private one">
  <img src="docs/screenshots/other-list.png" width="24%" alt="The other person's list">
  <img src="docs/screenshots/project.png" width="24%" alt="A project and its tasks">
  <img src="docs/screenshots/notifications.png" width="24%" alt="The switches for when a task notifies">
</p>

## What it does

- **Two lists:** each person has one, and either can do anything on both, such as
  add, edit, reorder, or complete a task.
- **Assigning:** a task put on the other person's list is there at once, marked
  with who it is from. Nothing interrupts them unless the task says to.
- **Notifications chosen task by task:** when it starts, when it's due, right now, or
  when it's done. One can also keep coming back, such as every two hours, until the
  task is done. The app's badge counts what is due.
- **Dates:** a due date, and a start date that keeps a task in Upcoming until then.
- **Someday:** a place for tasks with no plan yet, apart from the list.
- **Repeating tasks:** on a schedule or a while after the last time, with a choice
  of what a missed turn means, and a history of each time it was done.
- **Chores that take turns:** checking off one task can schedule another, such as the
  bathroom three days after the kitchen.
- **Projects and checklists:** tasks inside a project, and small steps inside a
  task.
- **Notes and photos:** links in a note open with a tap, and a photo shows on the
  list.
- **Private tasks:** the other person's phone never hears of one, for a gift to
  buy.
- **Recently Deleted:** a deleted task can be put back for 30 days, or permanently
  deleted sooner.
- **Offline:** you can see and change tasks without a signal, and edits made on both
  phones merge when they sync. Notifications need a connection.

<p align="center">
  <img src="docs/screenshots/task.png" width="24%" alt="A task with a note, a link, and a photo">
  <img src="docs/screenshots/checklist.png" width="24%" alt="A checklist, unfolded on the list">
  <img src="docs/screenshots/repeating.png" width="24%" alt="How a task repeats, and what happens if a turn is missed">
  <img src="docs/screenshots/history.png" width="24%" alt="Each time a repeating task was done, with its checklist">
</p>

The people and tasks in these pictures are made up.

## Run your own

There is no one-click install. [Run your own Honeydo](docs/run-your-own.md) tells
your agent what to create, change, and run: Apple developer records, your own
private server, your two names, and a TestFlight build for both phones.

## How it's built

The [iPhone app](docs/ios-app.md) and the
[server](docs/development-workflow.md#server) keep both lists in sync and
notify each person. The server runs in
[production](docs/development-workflow.md#deployment), and
[`bin/testflight`](docs/development-workflow.md#releasing-the-app) releases the
app to both people.
[jubishop/honeydo#1](https://github.com/jubishop/honeydo/issues/1) tracks the
first version. The [product brief](docs/product-brief.md) says what it does,
and the [architecture](docs/architecture.md) how it is built.

## Development

Run `bin/setup` after cloning; it needs Git, Python 3, and QMD, plus direnv
when the project has an `.envrc`. See the
[development workflow](docs/development-workflow.md) for this project's
commands and the [check schedule](docs/foundation/engineering-policy.md#checks)
for when to run `bin/check --documents-only`, `bin/check`, and
`bin/check --full`. The checks need ShellCheck, and on a Mac, Xcode;
`bin/doctor` diagnoses setup.

Hosted projects record their primary remote in
[Git remotes](docs/git-remotes.md); `bin/setup` never publishes repositories.

## Knowledge

- [Memory](memory/README.md): durable guidance and non-derivable context.
- [Docs](docs/README.md): designs, decisions, research, and reference guides.

Track work in the project's issue tracker. This project uses [Project Starter](https://github.com/jubishop/project-starter);
`.project-starter.json` records its release.

## License

Honeydo is released under the [MIT License](LICENSE). Project Starter files
keep their own license in [LICENSE.project-starter](LICENSE.project-starter).
