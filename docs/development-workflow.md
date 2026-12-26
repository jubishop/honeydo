---
status: current
---

# Development workflow

This page records this project's own commands and integrations. Shared rules
are in the [foundation pages](foundation/README.md).

## Setup

```sh
bin/setup
bin/doctor
bin/check --full
```

Setup needs Git, Python 3, and QMD, plus direnv when the project has an
`.envrc`, and checks also need ShellCheck; see
[required tools](foundation/knowledge-search.md#required-tools).
`bin/setup` then runs an executable `bin/setup-application`, when present, for
application dependencies such as `npm ci`; a new worktree runs it too.
Create `.envrc` only when the project needs environment settings, and review
it before running `direnv allow`; search does not need it.

## Checks

Follow the [check schedule](foundation/engineering-policy.md#checks).
`bin/check --full` runs the foundation checks, then `bin/check-application`,
which on a Mac with Xcode runs `bin/check-ios --reuse`, the
[Swift checks](#swift-checks). Elsewhere it runs only the
[shared package](#shared-package)'s and the [server](#server)'s tests. Hosted CI
does that on Linux, in the `swift:latest` container, so it checks neither the
formatting nor the app. Beside it, CI's `release` job builds and smoke tests the
server's [static binary](#static-binary).

### Swift checks

`bin/check-ios`, from the [`ios-app` bundle](ios-app/README.md), checks every
Swift part of Honeydo under the settings in `.project-starter.json`:

1. The Swift formatting of `ios/`, `shared/`, `server/`, and `harness/`.
2. The tests of the shared package, the server,
   [HoneydoKit](ios-app.md#layout), and the [harness](#harness), with
   `swift test`.
3. A Release build of the app for the Simulator.
4. The `Honeydo` test plan, which runs HoneydoKit's tests again on iOS, the
   hosted tests, and the UI tests, in an iPhone Simulator that it creates and
   deletes afterward.

A pass is recorded for the committed files that `checkedPaths` names, those
folders and the [`app-sync` bundle](app-sync/README.md)'s packages except their
Markdown, and for the `.swift-format` and AppTelemetry code that Project Starter
syncs, and lasts seven days. `bin/check-ios --reuse` skips a check that has
passed, and `bin/pre-push-application` refuses a push from a Mac that changes
those files without a recorded pass, so run `bin/check --full` or
`bin/check-ios` first. Evidence from the last three runs is in
`.build/xcode/check/`.

At most two such checks run on the primary Mac at once, across every repository
that uses the bundle; another waits. The Git config value `honeydo.testHost`
names a second Mac to run them on; set it once in a clone, with
`git config honeydo.testHost mac-mini`, and every worktree shares it.

## Shared package

`shared/` is the HoneydoSync library, which the server and the app use. It
defines the [sync design](sync-design.md)'s two people, task fields and limits,
which tasks each person receives, and the answer to `GET /v1/people`, on the
[`app-sync` bundle](app-sync/README.md)'s clocks, merge, and requests. The
bundle's own code is tested in Project Starter, where changes to it go. Run the
library's tests, or one suite with `--filter`, from the repository root:

```sh
swift test --package-path shared --filter MergeOutcomeTests
```

## Server

`server/` is the HoneydoServer library and the `honeydo-server` executable, which
serve the [sync design](sync-design.md#requests--2026-12-25)'s requests through
the bundle's [`AppSyncServer`](app-sync/README.md#the-server), on Hummingbird and
SQLite. It has everything there but push tokens and notifications. Run its
tests, or one suite with `--filter`, from the repository root:

```sh
swift test --package-path server --filter PrivacyTests
```

For Honeydo Dev in the Simulator, run it on port 3100 with the development
[app key](ios-app.md#app-key) and made-up names:

```sh
HONEYDO_DATA_DIRECTORY=.build/server-data PORT=3100 \
  HONEYDO_APP_KEY=honeydo-local-development-key \
  HONEYDO_OWNER_NAME=Ann HONEYDO_SECOND_PERSON_NAME=Ben \
  swift run --package-path server honeydo-server
```

`honeydo-server --help` lists every setting, and `honeydo-server rotate-feed`
does the server's part of a
[restore](sync-design.md#restoring-a-backup--2026-12-26). Each failure prints one
JSON line on standard error, without error messages or anything of a task, and
with `SENTRY_DSN` set also goes to the `honeydo-server`
[Sentry project](running-honeydo.md#sentry): the first of a kind at once, then at
most one an hour that counts the rest.

A migration in `server/Sources/HoneydoServer/HoneydoServer.swift` never changes
once a deployed server has run it; change the schema with a new one.

### Static binary

The server ships as one static binary for x86-64 Linux. `bin/build-server` builds
it into `.build/server/`, and `bin/smoke-server` serves the API from it on a
temporary database, syncing a private task with a photo as the owner's phone
would. CI runs both. The `app-sync` settings in `.project-starter.json` name the
package, the product, and that task, whose person is one of the IDs in
`shared/Sources/HoneydoSync/Person.swift`; the bundle's page
[describes them](app-sync/README.md#the-static-binary). A new setting that the
server requires goes in their `environment` too, with a made-up value.

To smoke test the server on a Mac, give the command a native build:

```sh
swift build --package-path server --product honeydo-server
bin/smoke-server server/.build/debug/honeydo-server
```

`bin/build-server` refuses Xcode's Swift, so to do on a Mac what CI does, run
both commands on the last commit in Docker, which must be able to run x86-64
programs. The container gets the commit on its standard input, so it needs no
folder shared with the Mac:

```sh
git bundle create --quiet - HEAD |
  docker run --rm --interactive --init --pull always swift:latest sh -euc '
    cat > /tmp/honeydo.bundle
    git clone --quiet /tmp/honeydo.bundle /checkout
    cd /checkout
    apt-get update
    apt-get install --yes --no-install-recommends python3
    bin/build-server
    bin/smoke-server'
```

## Harness

`harness/` runs phones against the server's application in process: each phone is
HoneydoKit on a database of its own, with a link to the server that a test can
cut, on the bundle's [`AppSyncHarness`](app-sync/README.md#the-harness). Its tests
cover Honeydo's own rules, such as each
[merge outcome](sync-design.md#merge-outcomes--2026-12-25) but those about
notifications, which tasks reach which phone, and a phone that changes hands. The
bundle's own tests, in Project Starter, cover the engine. It needs HoneydoKit, so
it runs only on the Mac. Run it, or one suite with `--filter`, from the
repository root:

```sh
swift test --package-path harness --filter RaceTests
```

To see two Simulators converge, run the [local server](#server) and
[Honeydo Dev](ios-app.md#run-the-dev-app) in two Simulators of your own, as one
person in each.

## Runtime and toolchain versions

Follow the
[version policy](foundation/engineering-policy.md#runtime-and-toolchain-versions).
Beside the foundation tools under [Setup](#setup), the Swift packages and the
iPhone app need:

- **Swift 6.4** or later, which comes with **Xcode 27** or later on macOS 27 and
  in the `swift:latest` container on Linux: each `Package.swift` declares
  `swift-tools-version: 6.4`.
- **iOS 27:** `IPHONEOS_DEPLOYMENT_TARGET` in `ios/Config/Base.xcconfig` and
  the package's platforms. The checks need an iOS 27 or later Simulator runtime.
- **GRDB 7.12.1** or later: `ios/HoneydoKit/Package.swift`, with the resolved
  versions in `ios/HoneydoKit/Package.resolved` and `harness/Package.resolved`.
- **Hummingbird 2.29.0** and **SQLiteNIO 1.13.3** or later: the bundle's
  `Packages/AppSyncServer/Package.swift`, with the resolved versions in
  `server/Package.resolved` and `harness/Package.resolved`.

## Deployment

Nothing deploys yet. The server is to deploy to the VPS `knight` through the
[`vps-service` bundle](vps-service/README.md), whose settings are recorded but
whose host setup isn't done. Those settings run the server's
[static binary](#static-binary), which CI builds but doesn't package yet. When
the project first deploys, describe how it deploys, how nonfunctional changes
skip deployment, and the manual override, following the
[deployment policy](foundation/engineering-policy.md#deployment-decisions).

## Sentry intake and triage

The `ios-app` bundle's
[Sentry intake and triage](../.agents/scripts/sentry-cli/README.md) tracks
each unresolved error issue and feedback item of `honeydo-ios` and
`honeydo-server` in a GitHub issue.
`.github/workflows/sentry-intake.yml` runs `bin/sentry-intake` every day at
14:00 UTC, or on `gh workflow run sentry-intake.yml`, with the token that
[Running Honeydo](running-honeydo.md#sentry) records. `bin/snissue` and
`bin/snfeedback` list the unresolved items and start an agent on the one
picked; they need the [`sentry` CLI](https://cli.sentry.dev) signed in.

## Project Starter

`.project-starter.json` records the installed Project Starter release, the
hashes of its managed files, and any
[bundles](foundation/engineering-policy.md#project-starter-bundles) the
project enables, with their settings. Update them with Project Starter's
`bin/sync`, and record any intentional local change as an override with its reason.
