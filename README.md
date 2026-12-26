# Honeydo

A native iPhone app where the two people of one household each keep their own
task list, see each other's, and assign each other tasks. Each phone keeps a
copy and works offline, and edits sync through a small Swift server. It ships
only through TestFlight.

The [iPhone app](docs/ios-app.md) and the
[server](docs/development-workflow.md#server) keep both lists in sync and
notify each person. The server runs in
[production](docs/development-workflow.md#deployment), and
[`bin/testflight`](docs/development-workflow.md#releasing-the-app) releases the
app to both people.
[jubishop/honeydo#1](https://github.com/jubishop/honeydo/issues/1) tracks the
first version. The [product brief](docs/product-brief.md) says what it does,
and the [architecture](docs/architecture.md) how it is to be built.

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
