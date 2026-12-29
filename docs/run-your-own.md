---
status: current
---

# Run your own Honeydo

Honeydo is a private app, made for one household. There is no download, and no
server to sign up for. But the source is public, under the
[MIT License](../LICENSE), and anyone with an agent could repurpose it to run
for themselves, on their own private server.

This page is for that agent. It lists in order what to create, change, and run,
and links to the pages that explain each step. Those pages describe the owner's
own setup, so read their IDs, addresses, and paths as examples. Nobody has
followed this page from start to finish yet, so expect to work some things out.

## What it takes

- **An Apple Developer Program membership,** for push notifications and
  TestFlight, which puts the app on both phones.
- **A Mac** with the
  [Xcode and tools](development-workflow.md#runtime-and-toolchain-versions) that
  the code needs, and two iPhones with iOS 27 or later.
- **A server:** a small x86-64 Linux machine that both phones can reach by a
  domain name over HTTPS.
- **A Sentry account,** for crash reports, or
  [the change that leaves them out](#3-make-the-code-yours).

## 1. Run it as it is

1. Copy the repository, and keep secrets such as the app key out of the copy if
   it is public. Its `AGENTS.md` and the files that `.project-starter.json` lists
   as managed follow the owner's tools. In a copy, change whatever you like.
2. Before creating or changing anything, run the
   [server](development-workflow.md#server) on the Mac and
   [Honeydo Dev](ios-app.md#run-the-dev-app) in the Simulator. They need no
   account and no key.

## 2. Create the Apple records

[Running Honeydo](running-honeydo.md#apple-developer) describes the owner's.
Yours are:

1. **Two App IDs,** one for the app and one for Honeydo Dev, both with the Push
   Notifications capability. Choose bundle IDs of your own, since each belongs to
   one team.
2. **A push key** (APNs) for the server, for both sandbox and production. Only
   the developer website creates one, and it can be downloaded once.
3. **An app record** in App Store Connect, on the app's own App ID. Only the
   website creates one, and no other app there can have its name, so "Honeydo"
   itself is taken.
4. **An internal TestFlight group** with both people, who first need to be users
   of your App Store Connect team. An internal group needs no Beta App Review.
5. **An App Store Connect API key,** for `bin/testflight`.

## 3. Make the code yours

The owner's values are written into these places:

| Value | Where to change it |
| --- | --- |
| Apple team | `DEVELOPMENT_TEAM` in `ios/Config/Base.xcconfig` |
| Bundle IDs | `Dev.xcconfig`, `Release.xcconfig`, `HoneydoAppTests.xcconfig`, and `HoneydoUITests.xcconfig` in `ios/Config/`; `bundleId` in `.project-starter.json`; and `topics` in `server/Sources/HoneydoServer/Devices.swift`, without which the server refuses your phones' push tokens |
| Server address | `HONEYDO_SERVER_URL` in `ios/Config/Release.xcconfig` |
| Sentry project | `dsn` in `ios/HoneydoKit/Sources/HoneydoKit/SentryReporter.swift`, and `sentryOrg` and `sentryProjects` in `.project-starter.json` |
| TestFlight group | `testflightGroup` in `.project-starter.json` |
| The other person's list | "His List" and "Her List" in `title(of:)` in `ios/HoneydoKit/Sources/HoneydoKit/PersonNames.swift`: the first is the title of the owner's list, the second that of the other person's |
| Log names | `subsystem` in `SentryReporter.swift` and, in the same folder, `TaskPhotos.swift` |
| The owner's hosting | `bundles.vps-service` in `.project-starter.json`, `ops/`, `.auto-deploy.json`, and in `.github/workflows/`, `vps-deploy.yml`, `sentry-intake.yml`, and in `check.yml`, the `deploy` job and the `release` job's steps that decide on, package, and upload a deployment |

- **Change the Sentry DSN before the first Release build.** Otherwise your
  phones' crashes and feedback go to this app's owner. To do without Sentry, have
  `SentryReporter` start nothing and remove Send Feedback, which sends through
  it.
- **Remove the owner's hosting,** or replace it with your own. It deploys to a
  machine that the owner's other, private repositories set up. `bin/check` then
  fails until `managed` in `.project-starter.json` no longer lists the files that
  you deleted.
- **The app's name and icons** are `HONEYDO_DISPLAY_NAME` in the two variants'
  `.xcconfig` files and the [icon script](ios-app.md#app-icons).
- **The two person IDs** in `shared/Sources/HoneydoSync/Person.swift` can stay.
  They mean nothing outside your own server.

Several tests check these values, so change them there too. This finds what is
left, tests included:

```sh
git grep -nE '34TKMKM889|artisanal-?software|jubishop\.com|sentry\.io/|Honeydo team|(His|Her) List' \
  -- ios server shared harness ops .github .project-starter.json
```

Then run [`bin/check-ios`](development-workflow.md#swift-checks), which tests the
app, the server, and both together.

## 4. Set up the server

1. **Make an app key** with `openssl rand -hex 32`. Every request carries it, and
   only the server and your builds should have it. The app has no other sign-in,
   so whoever has the key can read and change both lists, except that a private
   task needs someone to claim to be its person. The
   [app key gate](architecture.md#app-key-gate--2026-12-25) says why that is
   enough here.
2. **Build the server** with `bin/build-server`, on Linux or in the
   [container](development-workflow.md#static-binary) that the workflow page
   shows. It writes one static program, `honeydo-server`, to `.build/server/`.
   That container is deleted with everything in it when its command ends, so
   share a folder with it and have the command copy the program there last.
3. **Run it as a service** that starts with the machine, as a user of its own,
   with these settings. `honeydo-server --help` describes them all:

   | Setting | Value |
   | --- | --- |
   | `HONEYDO_APP_KEY` | The app key |
   | `HONEYDO_OWNER_NAME`, `HONEYDO_SECOND_PERSON_NAME` | The [two people's names](#5-name-the-two-people) |
   | `HONEYDO_DATA_DIRECTORY` | A folder that only the service can read, for the database and photos |
   | `PORT` | The port it listens on, on `127.0.0.1` unless `HOST` says otherwise |
   | `APPLE_TEAM_ID`, `APNS_KEY_ID`, `APNS_PRIVATE_KEY` | The team and [push key](development-workflow.md#push-notifications); without them, nothing notifies anyone |
   | `SENTRY_DSN` | Optional, for a Sentry project of the server's own |

4. **Put HTTPS in front of it,** with a reverse proxy such as Caddy and a domain
   name. The app requires it. `https://<your domain>/health` then answers `ok`.
5. **Back up the data folder** every day, somewhere off that machine. Copy its
   `honeydo.sqlite` with SQLite's own backup, such as the `sqlite3` shell's
   `.backup`, since a plain copy of a database in use can be corrupt. After
   putting a backup back, follow
   [restoring a backup](sync-design.md#restoring-a-backup--2026-12-26), or phones
   that saw later changes would miss new ones.

## 5. Name the two people

The app never contains anyone's name. Set `HONEYDO_OWNER_NAME` and
`HONEYDO_SECOND_PERSON_NAME` on the server, and each phone gets them at first
launch, when it asks which of the two is using it. Honeydo has exactly two
people, and nothing sets one above the other. Only the
[titles of the lists](#3-make-the-code-yours) depend on which is which.

## 6. Release the first build

Deploy the server first, since an app ahead of its server can lose what it
sends. Then either:

- **Use `bin/testflight`,** as
  [releasing the app](development-workflow.md#releasing-the-app) describes, from
  a clean checkout of your own `origin/main`, with `--notes "<text>"`. It needs
  the API key, the app key in the `buildSecrets` file that
  `.project-starter.json` names, `gh`, and the `sentry` CLI. Delete the
  `ios-v` tags that came with the copy first, from `origin` too, which it fetches
  them from, since it takes them for your earlier builds.
- **Or archive in Xcode** and upload from its Organizer, with the app key in
  `ios/Config/AppKey.xcconfig`, as [app key](ios-app.md#app-key) shows. That
  needs neither Sentry nor `gh`.

Install the build on both phones from TestFlight, pick a person on each, and
assign a task from one to the other with "Right now" on. If it arrives with a
notification, everything works.

A TestFlight build stops opening 90 days after its upload, so upload a new one
before then, even when nothing changed.
[`bin/refresh-testflight`](ios-app/README.md#a-testflight-only-app) does that on
a schedule.
