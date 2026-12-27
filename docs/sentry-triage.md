---
status: current
---

# Sentry triage

What the Sentry analysis skills need to know about Honeydo, which reports to the
`honeydo-ios` and `honeydo-server` projects that
[Running Honeydo](running-honeydo.md#sentry) lists.

## Releases and commits

- **`honeydo-ios`:** an event's `git-commit-hash` tag is its build's full commit
  SHA. The release `com.artisanalsoftware.Honeydo@<version>+<build>` is the Git
  tag `ios-v<version>b<build>`.
- **`honeydo-server`:** an event's release is its build's full commit SHA.

## App reports

Beside crashes, fatal hangs, and MetricKit's diagnostics, the app sends the
errors that HoneydoKit's `SentryReporter` names: `LaunchFailure`, for a database
that wouldn't open, and the `Sync` types, which also cover notifications and the
request for the two people's names. Each pair of type and value makes one Sentry
issue, and an event's only stack trace shows the code that reported the error,
not where it arose. Before 1.0.1 (3), sync's own `SyncFailure` gave only the
error's type, not its domain and code.

The app reports each problem once a launch, so event counts understate it. It
reports nothing when the phone is offline, its build is too old for the server,
or a request times out or gets a 5xx: look for a 5xx in the server's reports.

The user is the person's ID, one of the two in
`shared/Sources/HoneydoSync/Person.swift`. MetricKit's reports of an earlier run
carry none.

## Server evidence

- **Reports:** an event's exception type is the error's Swift type and its value
  the failure's event name, which is the type when there is no error. Its
  `failure` context holds the rest, and tells apart two issues with one title,
  such as two routes' SQLite errors. Sentry gets the first failure of a kind at
  once, then at most one report an hour, whose `folded` counts the failures it
  stands for.
- **Journal:** every failure also prints one JSON line, which `knight` keeps for
  30 days. Read them as `root` at its tailnet address with
  `journalctl --namespace=honeydo`. Find a report's by its `requestId`, or when it
  has none, as for a notification that couldn't be sent, by its event name in the
  hour before the report. No other request is logged, a refused one included.
- **Database:** `records` holds each task, with the clock of each field's last
  write, which starts with its time in milliseconds. `devices` holds the phones
  that get notifications, and `notifications` those to come and the last day's.
  Copy it into the triage's working directory to read it, which changes nothing
  on `knight`:

  ```sh
  ssh root@<knight's tailnet address> runuser -u honeydo -- python3 - \
    ><dir>/production.sqlite <<'PY'
  import sqlite3, sys
  live = sqlite3.connect("file:/var/lib/honeydo/honeydo.sqlite?mode=ro", uri=True)
  sys.stdout.buffer.write(live.serialize())
  PY
  ```

## Feedback

The app sends the message, up to three screenshots, and breadcrumbs, which show
changes in the phone's connection but no requests, nor any titles or labels of
screens and taps. It keeps no log file, so the absence of logs is no defect.

`search_related_errors.py --bundle` finds only the sender's errors from the
minutes before the report. When sync or a notification could be involved, also
search everyone's reports, the server's included, from a day or more earlier,
since a launch reports a problem only once and the other phone may have failed
to send the change:

```sh
search_related_errors.py --query environment:production \
  --period <UTC start>Z..<UTC end>Z --out <dir>/sync.json
```

## Privacy

A [private task](product-brief.md#private-tasks--2026-12-25) is hidden from the
other person, and the owner reads the private report. So leave out of that
report too what a private task of the second person's holds, even when their
message or screenshot shows it.
