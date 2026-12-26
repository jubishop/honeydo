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
[shared package](#shared-package)'s tests. Hosted CI does that on Linux, in the
`swift:latest` container, so it checks neither the formatting nor the app.

### Swift checks

`bin/check-ios`, from the [`ios-app` bundle](ios-app/README.md), checks every
Swift part of Honeydo under the settings in `.project-starter.json`:

1. The Swift formatting of `ios/` and `shared/`.
2. The tests of the shared package and [HoneydoKit](ios-app.md#layout), with
   `swift test`.
3. A Release build of the app for the Simulator.
4. The `Honeydo` test plan, which runs HoneydoKit's tests again on iOS, the
   hosted tests, and the UI tests, in an iPhone Simulator that it creates and
   deletes afterward.

Those settings leave `server` and `harness` out of `packageTests` and `lintRoots`
until each folder of the planned
[layout](architecture.md#repository-layout--2026-12-25) arrives, and the change
that adds a folder puts it back.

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

`shared/` is the HoneydoSync library, which the app and the server are both to
use. It defines the [sync design](sync-design.md)'s two people, task fields and
limits, and which tasks each person receives, on the
[`app-sync` bundle](app-sync/README.md)'s clocks, merge, and requests. The
bundle's own code is tested in Project Starter, where changes to it go. Run the
library's tests, or one suite with `--filter`, from the repository root:

```sh
swift test --package-path shared --filter MergeOutcomeTests
```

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
  version in `ios/HoneydoKit/Package.resolved`.

## Deployment

Nothing deploys yet. The server is to deploy to the VPS `knight` through the
[`vps-service` bundle](vps-service/README.md), whose settings are recorded but
whose host setup isn't done. When the project first deploys, describe how it deploys,
how nonfunctional changes skip deployment, and the manual override, following
the [deployment policy](foundation/engineering-policy.md#deployment-decisions).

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
