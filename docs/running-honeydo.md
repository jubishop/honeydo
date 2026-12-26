---
status: current
---

# Running Honeydo

This page lists the Apple and Sentry records Honeydo runs on, created on
2026-12-25 for jubishop/honeydo#5 and jubishop/honeydo#6, and its
[production server](#production-server)'s. App IDs, record IDs, key IDs, and the
iOS DSN identify records and are not secret. Never put a private key, token, or
the server DSN in this public repository, an issue, a PR, or a log.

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
original, and the owner's private home repository tracks it as a second copy. The
server reads it, the key ID, and the team ID from its
[push settings](development-workflow.md#push-notifications).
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
visible. TestFlight invited both itself once the first build finished
processing. `bin/testflight --add-tester <email>` adds and invites anyone new.
The second member's name and email stay in `~/.config/honeydo/testflight.env`,
outside this repository.

**First build:** 1.0.1 (1), tagged `ios-v1.0.1b1`, reached the group on
2026-12-26 for jubishop/honeydo#14. Only Simulators had run the app until then,
so nobody had tried five things: a push to a real iPhone through Apple's
production service, sending offline edits in the background, taking a photo with
the camera, setting up a phone from another's backup, and a launch before the
phone's first unlock after a restart, as for a notification's button.
jubishop/honeydo#36 checks what the first phones show.

## Sentry

Both projects are in Sentry organization `artisanal-software`, under team
`artisanal-software`, with data scrubbing and IP address scrubbing on and AI
feedback spam detection off. `honeydo-ios` also has the
[rule that removes the sender's location](../.agents/scripts/sentry-cli/README.md#setup).

| Record | Purpose |
| --- | --- |
| Project `honeydo-ios` (Apple iOS), ID `4512666709983232` | App crashes, errors, and feedback |
| Project `honeydo-server` (Other), ID `4512666710048768` | The Swift server's failure reports; its DSN is in production's `app.env` |
| Internal integration "honeydo GitHub Sentry intake", slug `honeydo-github-sentry-intake-0146fa`, with `org:read`, `project:read`, `event:read`, and `event:write` | Its token, ID `11282768`, is the `SENTRY_AUTH_TOKEN` secret of this repository's GitHub `sentry` environment, which accepts only `main`, for the [Sentry intake](development-workflow.md#sentry-intake-and-triage); no other copy exists |

The `honeydo-ios` DSN is public, because the Release app contains it:

```text
https://0b6e027eeb8d3b71fefc6ed60c757a69@o4508469263663104.ingest.us.sentry.io/4512666709983232
```

**Intake token:** Sentry mints tokens only for a signed-in session, so this
one came from the owner's signed-in Safari, through Sentry's
`POST /api/0/sentry-apps/<slug>/api-tokens/`; the API, with the owner's user
token, created the integration. To replace the token, mint a new one the same
way, store it with `gh secret set SENTRY_AUTH_TOKEN --env sentry`, and delete
the old one.

## Production server

The server runs on the shared VPS `knight`, as
[deployment](development-workflow.md#deployment) describes, on these records,
created on 2026-12-26 for jubishop/honeydo#11. Their credentials stay in
`/etc/honeydo` on `knight`, the owner's `~/.config/honeydo`, and the GitHub
environment's secrets.

| Record | Purpose |
| --- | --- |
| Cloudflare DNS record `honeydo.jubishop.com`, a proxied `A` record to `knight` | The public hostname, with no Cloudflare Access, since the server checks its own app key |
| Configuration Rule "Honeydo strict origin TLS" in `jubishop.com` | Full (strict) TLS to the origin for that hostname |
| Cloudflare Origin CA certificate for `honeydo.jubishop.com`, ECDSA, expiring 2041-12-22 | The certificate Caddy serves from `/etc/caddy/certs/honeydo.pem` |
| R2 bucket `honeydo-backups`, private, Standard, in western North America | The restic repository for backups |
| Cloudflare account token "Honeydo VPS backups", with Workers R2 Storage Bucket Item Write on that bucket only | The backups' object credential in `backup.env` |
| GitHub environment `production`, deploying only from `main` | The deploy job's secrets: `VPS_DEPLOY_HOST`, `VPS_DEPLOY_KEY`, `VPS_DEPLOY_KNOWN_HOSTS`, `TS_OAUTH_CLIENT_ID`, and `TS_AUDIENCE` |
| Deploy key `honeydo-github-actions-production`, Ed25519 | `VPS_DEPLOY_KEY`, whose forced command on `knight` runs only `/usr/local/sbin/honeydo-receive-release` |
| Tailscale federated identity "Honeydo", `Ts7bVv4Bq611CNTRL-kfpu2GcGiA21CNTRL`, with the writable `auth_keys` scope and `tag:ci`, limited to the subject `repo:jubishop@13165/honeydo@1512208748:environment:production` | Lets the deploy job join the tailnet as an ephemeral `tag:ci` node; its client ID and audience are `TS_OAUTH_CLIENT_ID` and `TS_AUDIENCE` |
| UptimeRobot keyword monitor "Keyword on honeydo.jubishop.com/health", ID `805170732` | Sends `GET https://honeydo.jubishop.com/health` every five minutes and emails the owner when the answer lacks `ok`. Keep it on `GET`, since the server answers `HEAD /health` with 401 |

Agents created all of them, with the keys in the owner's `~/.env`, the `gh`
sign-in, and SSH, and can replace them the same way.
