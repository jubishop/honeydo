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
which tests `bin/erase-test-tasks` and how `bin/screenshots` stops and, on a Mac
with Xcode, runs `bin/check-ios --landing --reuse`, the
[Swift checks](#swift-checks). Elsewhere it runs only the
[shared package](#shared-package)'s and the [server](#server)'s tests after
that. Hosted CI's `repository` job does so on Linux, in the `swift:latest`
container, so it doesn't check the formatting, the app, or the
[harness](#harness). Its `release` job builds and smoke tests the
server's [static binary](#static-binary), and its `check` job passes only when both
others do, before a push to `main` [deploys](#deployment).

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
   deletes afterward. With `--landing`, only the UI tests run that the map below
   selects for the change since `origin/main`.

[`ios/ui-tests.json`](../ios/ui-tests.json) maps each UI test class to files, as
[landing checks](ios-app/README.md#landing-checks) describes. A file selects only
the few classes that test it most directly, not every class that passes through
it or asserts text it holds, and a file that most changes touch, such as
`ListModel.swift`, selects at most about a quarter of the UI tests' time. So a
landing can miss a UI bug elsewhere, a cost the owner accepted on 2026-12-29: a
TestFlight release first runs `bin/check-ios` alone, which runs every UI test. A
pair the map leaves out is therefore no defect. When a change does break a class
that its files don't select, add them to that class's entry. A new class needs
its entry there.

A pass is recorded for the committed files that `checkedPaths` names, those
folders and the [`app-sync` bundle](app-sync/README.md)'s packages except their
Markdown, and for the `.swift-format` and AppTelemetry code that Project Starter
syncs, and lasts seven days. `--reuse` skips a check that has
passed, and `bin/pre-push-application` refuses a push from a Mac that changes
those files without a recorded pass, so run `bin/check --full` or
`bin/check-ios --landing` first. Evidence from the last three runs is in
`.build/xcode/check/`.

At most two such checks run on the primary Mac at once, across every repository
that uses the bundle; another waits. The Git config value `honeydo.testHost`
names a second Mac to run them on; set it once in a clone, with
`git config honeydo.testHost mac-mini`, and every worktree shares it.

## Shared package

`shared/` is the HoneydoSync library, which the server and the app use. It
defines the [sync design](sync-design.md)'s two people, task fields and limits,
which tasks each person receives, when a repeating task's turns come, and the
answer to `GET /v1/people`, on the [`app-sync` bundle](app-sync/README.md)'s
clocks, merge, and requests. The bundle's own code is tested in Project Starter,
where changes to it go. Run the library's tests, or one suite with `--filter`,
from the repository root:

```sh
swift test --package-path shared --filter MergeOutcomeTests
```

## Server

`server/` is the HoneydoServer library and the `honeydo-server` executable, which
serve the [sync design](sync-design.md#requests--2026-12-25)'s requests through
the bundle's [`AppSyncServer`](app-sync/README.md#the-server), on Hummingbird and
SQLite. Its tests send notifications to
[`FakeAPNs`](../server/Sources/FakeAPNs/FakeAPNs.swift), a stand-in for Apple's
push service, on a clock they move. Run them, or one suite with `--filter`, from
the repository root:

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

Without the [push key](#push-notifications)'s settings, it sends no
notifications and says so as it starts.

`honeydo-server --help` lists every setting, and `honeydo-server rotate-feed`
does the server's part of a
[restore](sync-design.md#restoring-a-backup--2026-12-26). Each failure prints one
JSON line on standard error, without error messages or anything of a task, and
with `SENTRY_DSN` set also goes to the `honeydo-server`
[Sentry project](running-honeydo.md#sentry): the first of a kind at once, then at
most one an hour that counts the rest.

A migration in `server/Sources/HoneydoServer/HoneydoServer.swift` never changes
once a deployed server has run it; change the schema with a new one.

### Push notifications

The server signs what it sends to Apple with the
[Honeydo APNs key](running-honeydo.md#apple-developer), from three settings:

| Setting | Value |
| --- | --- |
| `APPLE_TEAM_ID` | `34TKMKM889` |
| `APNS_KEY_ID` | `H5842PW8XS` |
| `APNS_PRIVATE_KEY` | The `.p8` file's text, or for an environment file, only the base64 between its first and last lines, on one line |

If some are missing or can't be read, the server reports that and runs without
sending. What it would have sent waits up to a day for the settings.

To send real notifications to Honeydo Dev, start the local server with the three
set, reading the key from its file, which prints nothing:

```sh
APPLE_TEAM_ID=34TKMKM889 APNS_KEY_ID=H5842PW8XS \
  APNS_PRIVATE_KEY="$(cat ~/.config/honeydo/keys/AuthKey_H5842PW8XS.p8)" \
  HONEYDO_DATA_DIRECTORY=.build/server-data PORT=3100 \
  HONEYDO_APP_KEY=honeydo-local-development-key \
  HONEYDO_OWNER_NAME=Ann HONEYDO_SECOND_PERSON_NAME=Ben \
  swift run --package-path server honeydo-server
```

A Simulator on a Mac with Apple silicon gets them as an iPhone does, whether or
not the app is running. Its background task, which sends what a notification's
button wrote without a connection, never runs there, so the edit goes when the
app next opens. HoneydoKit's tests cover that task instead.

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
[merge outcome](sync-design.md#merge-outcomes--2026-12-25), which tasks and
photos reach which phone, a phone that changes hands, and notifications from the
server through `FakeAPNs` to a phone and its buttons. The bundle's own tests, in
Project Starter, cover the engine. It needs HoneydoKit, so it runs only on the
Mac. Run it, or one suite with `--filter`, from the repository root:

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
- **AsyncHTTPClient 1.37.1** and **swift-crypto 5.4.0** or later, which send and
  sign notifications: `server/Package.swift`, resolved in the same two files.

## Releasing the app

`bin/testflight`, from the [`ios-app` bundle](ios-app/README.md#releases),
releases the app to the "Honeydo team" TestFlight group from a clean checkout of
`origin/main`. It checks the commit with `bin/check-ios --reuse`, archives the
Release app with the next build number, uploads its debug files to Sentry and the
build to App Store Connect, tags the commit `ios-v<version>b<build>`, creates its
GitHub release, waits until the group can install the build, and invites whoever
TestFlight hasn't yet. Its `--help` gives every step and what it needs.

- **Notes:** `--notes "<text>"` gives What to Test, which the tag and the public
  GitHub release repeat, so it names no one. Without it, `llm` drafts the notes
  from the changes since the build the group has, so the first build needs it.
- **Retrying:** running it again on the same commit resumes a release that
  already uploaded its build, and `--distribute-only` retries what follows the
  upload once `main` has moved on.
- **App key:** it reads `HONEYDO_APP_KEY` from `~/.config/honeydo/build.env`, and
  the archive fails without a usable [one](ios-app.md#app-key).
- **Version:** `bin/version` prints or changes the marketing version. A
  TestFlight version has three parts, such as 1.0.1.
- **Testers:** `--testers` lists the group, with names and email addresses, which
  stay out of the repository, issues, and logs.
- **Database:** a shipped build freezes the migrations it ran, as the
  [app's rules](../ios/AGENTS.md#project) say.

### Trying a Release build against production

To try a Release build before releasing it, build it for a Simulator of your
own, as [Run the Dev app](ios-app.md#run-the-dev-app) does for Dev, but with these
settings, and install `Release-iphonesimulator/Honeydo.app`:

```sh
env -u SDKROOT xcodebuild build -quiet -project ios/Honeydo.xcodeproj \
  -scheme Honeydo -configuration Release \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath ios/build/DerivedData \
  HONEYDO_APS_ENVIRONMENT=development \
  HONEYDO_APP_KEY="$(sed -n 's/^HONEYDO_APP_KEY=//p' ~/.config/honeydo/build.env)"
```

A Simulator's push token works only in Apple's sandbox, which the first setting
has the production server use for that phone. The household's real tasks are
there, so add only private tasks, which the other person never sees, and begin
each title with "Honeydo check: ". Afterward:

1. Delete the tasks in the app and let it sync. They would stay in that person's
   Recently Deleted for 30 days, so erase them from the server and every phone:
   `bin/erase-test-tasks root@<knight's tailnet address>` lists the deleted tasks
   with such a title, those that went with their project included, and with their
   IDs added, erases them. It refuses any other task.
2. Send `DELETE /v1/devices/<install ID>`, whose ID is `phoneID` in the app's
   `syncState` table, or the server goes on sending that person's notifications to
   the Simulator.

## Deployment

The server runs on the VPS `knight` as `honeydo-web.service`, deployed by
Project Starter's `vps-service` bundle, whose [page](vps-service/README.md)
describes the deploy kit, releases, isolation, backups, and recovery. Its
settings are under `bundles.vps-service` in `.project-starter.json`: the
`honeydo` user, loopback port 3100, `HONEYDO_DATA_DIRECTORY=/var/lib/honeydo`,
and backups of `honeydo.sqlite` and `photos/`.
[Running Honeydo](running-honeydo.md#production-server) lists the records it
runs on.

- **Deploys:** a push to `main` runs the check workflow, whose `release` job
  packages the [static binary](#static-binary) with its `REVISION`. Once the
  `check` job, which gathers the other jobs' results, passes, the `deploy` job
  hands the release to `knight`. There the database is backed up,
  `/opt/honeydo/current` switches to the release, and `honeydo-web` restarts,
  rolling back unless `/health` answers. The job then requires
  `https://honeydo.jubishop.com/health` to answer through Cloudflare. The server
  migrates its database when it starts, so the settings list no activation
  commands, and a rollback keeps the migrations, so keep each compatible with
  the release before it.
- **Skipping:** a push of only Markdown runs no checks and deploys nothing. A
  commit to only Markdown and the settings' `deploySkipPaths`, such as `ios/`,
  [never deploys](vps-service/README.md#paths-that-never-deploy). Any other that
  changes nothing a release or the deploy kit holds, such as tooling, skips
  deployment with the trailers `Honeydo-Deploy: skip` and
  `Honeydo-Deploy-Reason: <why>`, as
  [skipping a deployment](vps-service/README.md#skipping-a-deployment)
  describes. Project Starter's syncs take them from `syncCommitTrailers` in
  `.project-starter.json`.
- **Manual override:** run the Repository checks workflow on `main`, as
  `gh workflow run check.yml --ref main` does, which always deploys.
- **Deploy kit:** a change to `ops/vps-service/`, `ops/host/`, `ops/Caddyfile`,
  or the bundle's settings changes the kit. Within minutes of one reaching
  `main`, the owner's `~/bin/auto-deploy`, through `.auto-deploy.json`,
  applies a changed Caddy site to `knight`'s shared Caddyfile, installs that
  kit there, and reruns the deployment if it was refused first;
  `~/bin/auto-deploy honeydo` does so at once. To install one from
  elsewhere, run
  `bin/install-deploy-kit root@<knight's tailnet address> <revision>` in a
  trusted checkout.
- **Secrets:** `/etc/honeydo/app.env`, readable only by root, holds
  `HONEYDO_APP_KEY`, the two people's names, `SENTRY_DSN`, and the three
  [push settings](#push-notifications), with the key on one line, plus
  `HONEYDO_IOS_MINIMUM_BUILD` when one is set. `/etc/honeydo/backup.env` holds
  the backup and alert settings. The owner's `~/.config/honeydo` has recovery
  copies of both, and vps-infra's alert settings sync keeps `backup.env`'s alert
  lines current in both places. After changing `app.env`, restart `honeydo-web`.

### Restoring a backup

Restore as [restoring data](vps-service/README.md#restoring-data) describes,
with two more steps. After step 4 installs the restored database, and before step
5 starts the units, rotate the feeds as root, as
[restoring a backup](sync-design.md#restoring-a-backup--2026-12-26) requires, so
every phone reconciles:

```sh
systemd-run --quiet --wait --pipe --uid=honeydo --gid=honeydo \
  --property=EnvironmentFile=/etc/honeydo/app.env \
  --setenv=HONEYDO_DATA_DIRECTORY=/var/lib/honeydo \
  /opt/honeydo/current/honeydo-server rotate-feed
```

It prints each feed's new ID. It needs the people's names, so it reads
`app.env`, as the service does. Without the rotation, a phone that pulled past
the restored `head` can silently skip the writes that reuse sequence numbers it
already passed.

Last, after step 5, open the app on each phone. The rotation also drops every
push token, so a phone gets no notification until its app registers again, which
it does each time it opens.

## Sentry intake and triage

The `ios-app` bundle's
[Sentry intake and triage](../.agents/scripts/sentry-cli/README.md) tracks
each unresolved error issue and feedback item of `honeydo-ios` and
`honeydo-server` in a GitHub issue.
`.github/workflows/sentry-intake.yml` runs `bin/sentry-intake` every day at
14:00 UTC, or on `gh workflow run sentry-intake.yml`, with the token that
[Running Honeydo](running-honeydo.md#sentry) records. `bin/snissue` and
`bin/snfeedback` list the unresolved items and start an agent on the one
picked; they need the [`sentry` CLI](https://cli.sentry.dev) signed in. The
analysis skills read [Sentry triage](sentry-triage.md) for what is Honeydo's own.

## Project Starter

`.project-starter.json` records the installed Project Starter release, the
hashes of its managed files, and any
[bundles](foundation/engineering-policy.md#project-starter-bundles) the
project enables, with their settings. Update them with Project Starter's
`bin/sync`, and record any intentional local change as an override with its reason.
