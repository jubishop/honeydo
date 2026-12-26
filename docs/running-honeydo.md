---
status: current
---

# Running Honeydo

This page lists the Apple records Honeydo runs on, created on 2026-12-25 for
jubishop/honeydo#5. App IDs, record IDs, and key IDs identify records and are
not secret. Never put a private key in this public repository, an issue, a PR,
or a log.

## Apple Developer

Every record belongs to Apple developer team `34TKMKM889`.

| Record | Purpose |
| --- | --- |
| App ID `com.artisanalsoftware.Honeydo`, named "Honeydo", resource ID `S83XUD56MW` | The Release app |
| App ID `com.artisanalsoftware.Honeydo.dev`, named "Honeydo Dev", resource ID `AHW7L8G2G9` | The Dev variant |
| APNs key "Honeydo APNs", key ID `H5842PW8XS`, team scoped, for sandbox and production | Signs the server's push requests |

Both App IDs have the Push Notifications capability, and In-App Purchase,
which Apple turns on for every explicit App ID. Both were registered through
the App Store Connect API with the "Agents" key below.

**Push key:** the key came from the owner's signed-in Safari, since only the
developer website creates keys. Apple allows one download, so
`~/.config/honeydo/keys/AuthKey_H5842PW8XS.p8` on the owner's Mac is the
original, and the owner's private home repository tracks it as a second copy.
Apple allows each team two team-scoped keys per environment, and this one and
Screenr's fill both, so another app needs topic-specific keys. Those cover one
environment each, which is why Honeydo's one key is team scoped.

## App Store Connect

| Record | Purpose |
| --- | --- |
| App "Jubi Honeydo", Apple ID `6852344950`, SKU `honeydo-ios`, primary locale `en-US` | The app record for TestFlight, on the Release App ID |
| TestFlight internal group "Honeydo team", ID `a6668265-6a94-4934-909d-a2703289febb` | Internal testing, with access to every build |
| API key "Agents", key ID `A9CMX47R79`, Admin role | The team key the owner's other apps also use; its `.p8` file stays on the owner's Mac at the path in `ASC_KEY_PATH`, and the owner's shell exports `ASC_KEY_ID` and `ASC_ISSUER_ID` |

**App name:** App Store Connect refused the name "Honeydo", because another
account already uses it. "Jubi Honeydo" only labels the record in App Store
Connect and TestFlight; the app's home screen name comes from its build.

**Creating the record:** the API refuses to create apps, so the record came
from the owner's signed-in Safari, as
[Groceries' did](https://github.com/jubishop/groceries/blob/main/docs/running-groceries.md#app-store-connect).

**Testers:** the group has both household members: the owner, and the second
member, a Marketing-role App Store Connect user with only Groceries and Honeydo
visible. App Store Connect lists both as `NOT_INVITED` until a build exists, so
once the first one reaches the group, run
`bin/testflight --add-tester <email>` for each still listed that way, which
sends TestFlight's invitation. The member's name and email stay in
`~/.config/honeydo/testflight.env`, outside this repository.
