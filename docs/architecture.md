---
status: current
---

# Architecture

Honeydo is a Swift iPhone app and a Swift sync server on the VPS `knight`,
modeled on [Groceries](https://github.com/jubishop/groceries) and sharing its
sync code. Its parts are the [app](ios-app.md), which
[ships](development-workflow.md#releasing-the-app) through TestFlight, the
[server](development-workflow.md#server), which
[deploys](development-workflow.md#deployment) to `knight`, the
[shared package](development-workflow.md#shared-package) both use, and the
[harness](development-workflow.md#harness), which tests them together. The
[product brief](product-brief.md) defines what it does, and the
[sync design](sync-design.md) its data model, what each phone receives, and how
notifications are scheduled and sent.

The owner made these decisions on 2026-12-25, except those marked as the
agent's.

## Accepted decisions

### Groceries' stack — 2026-12-25

**Decision:** The app is native Swift with a local database, and works offline.
It syncs through Honeydo's own server, separate from Groceries', written in
Swift with SQLite and running on `knight`. The app uses GRDB and the server
Hummingbird and SQLiteNIO, as Groceries' do (agent).

**Why:** Groceries already proves this design and its tooling for the same
household, and a server can send push notifications.

**Rejected:** CloudKit sharing, which needs no server but can't be tested
automatically and is hard to debug.

### Shared sync code — 2026-12-25

**Decision:** Groceries' sync code moves into a Project Starter bundle first,
Groceries moves onto it, and Honeydo is built on it. It covers what isn't about
groceries: clocks, merging, the phone's offline queue and sync engine, and the
server's change feed. The sync design lists
[what it must let an app define](sync-design.md#what-the-shared-code-must-let-an-app-define).
It is now the [`app-sync` bundle](app-sync/README.md), which Groceries runs on.

**Why:** The owner wants no second copy to drift, as with the `ios-app` and
`vps-service` bundles. The accepted cost is that Honeydo waits for it, and that
Groceries' working code changes.

**Rejected:** starting from a copy and sharing later, which the agent
recommended for a sooner v1.

### Private tasks never leave the server — 2026-12-25

**Decision (agent):** The server sends each phone only the tasks its person may
see, through
[a change feed for each person](sync-design.md#what-each-phone-receives--2026-12-25),
so a private task never reaches the other phone, and one made private after the
other phone has it disappears there. The app alone decides
[who may change what](product-brief.md#either-person-can-change-any-task--2026-12-26):
the server accepts any change from either phone.

**Why:** Groceries sends every phone everything, so this is the main way
Honeydo's sync differs, and the shared code has to allow for it. A task only
hidden by the app would still sit in the other phone's database. Nobody else can
use the server, and the owner builds the app on trust, so refusing edits there
would add failures for a phone to recover from and protect nothing.

### The server sends every notification — 2026-12-25

**Decision (agent):** The server sends all notifications through Apple's push
service, including those at a task's chosen times, rather than the phone scheduling its
own. It also sends the badge's count, which changes at midnight with no edit. The
sync design says [how](sync-design.md#scheduling-notifications--2026-12-25).

**Why:** A phone that hasn't opened the app since a task was assigned doesn't
know of the task, so it couldn't schedule its notification. One sender also
can't notify twice. The accepted cost is that a task created or snoozed offline
can't notify until the phone syncs.

### App key gate — 2026-12-25

**Decision (agent):** As in Groceries, a build-time app key, injected from
`~/.config/honeydo` and never committed, goes with every request, and the server
rejects any request without it. The two people's names live only in the server's
own configuration.

**Why:** With no sign-in, the server still has to refuse other clients, and this
repository is public.

### Repository layout — 2026-12-25

**Decision (agent):** As in Groceries, `ios/` holds the Xcode project, a thin
app target, and the HoneydoKit package; `shared/` the record types and rules the
app and server share; `server/` the server; and `harness/` the tests that sync
two phones with it. Bundles sync their Swift packages into `Packages/`.

**Why:** One test run can then cover two phones and the server.

### Names and identifiers — 2026-12-25

**Decision (agent, routine):** The domain is `honeydo.jubishop.com`, the server
listens on loopback port 3100, the bundle ID is
`com.artisanalsoftware.Honeydo`, and the Sentry projects are `honeydo-ios` and
`honeydo-server` in the `artisanal-software` organization.
[Running Honeydo](running-honeydo.md) lists the records made with them.

**Why:** They follow Groceries' pattern, and no app on `knight` uses that port.
