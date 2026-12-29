# Documents

Store designs, decisions, research, and reference guides here. Use
[memory](../memory/README.md) for durable guidance and non-derivable context
and the project's issue tracker for tracked work and acceptance criteria.

## Page format

Every ordinary document has a clear title, an opening summary, and one status
field:

```yaml
---
status: current
---
```

Use `draft` while a document is in progress, `current` for the current
reference or plan, `superseded` when another document replaces it, and
`archived` when it is no longer active. A current design does not prove it was
implemented or approved. Keep superseded and archived documents under
`archive/`, with a replacement link when one exists.

Frontmatter values are one-line strings: plain text, JSON-style double quotes,
or YAML single quotes. Only `status` is defined for ordinary docs, and README
indexes need no frontmatter. Extend the schema deliberately if needed.

## Decisions and evidence

Record each accepted decision in its authoritative document before moving to
the next interview question, with the date, the user's reason or an
established constraint, and any material tradeoff. Say when a reason is
unknown. Keep recommendations, open questions, and accepted decisions
separate; silence is not approval. Keep each decision in one place, link to it
elsewhere, and explain what supersedes it when it changes.

Give changing external facts a source and verification date when useful, and
review them when related work depends on them. Do not store interview
transcripts or task checklists here.

## Organization and links

Follow the [Markdown guidance](foundation/engineering-policy.md#markdown-pages).
Keep small projects flat, and add folders such as `research/` when needed.
Link every active page, `README.md` pages outside `archive/` included, from
this index, directly or through another README index, and remove archived
pages from active indexes. Use relative file links and ordinary heading
anchors; ATX and setext headings, duplicate heading slugs, and explicit HTML
`id` anchors are supported.

Exclude generated docs through `checks.exclude` in `.config/knowledge.json`,
and align QMD exclusions when they should not be searched. Never exempt
hand-written pages to bypass failed checks.

## Active pages

- [Product brief](product-brief.md): what Honeydo does, and the owner's
  product decisions.
- [Architecture](architecture.md): the stack, the shared sync code, private
  tasks, and notifications.
- [Sync design](sync-design.md): a task's fields, what each phone receives, merge
  outcomes, dates, notifications and the badge, restoring a backup, and what the
  shared sync code must let an app define.
- [iPhone app guide](ios-app.md): the app's layout, screens, variants, app key,
  database, sync, photos, notifications, and Sentry reports, and how to test and
  run it.
- [Running Honeydo](running-honeydo.md): the Apple, Sentry, and production server
  records, their identifiers, and where their secrets are kept.
- [Run your own Honeydo](run-your-own.md): what someone's agent creates, changes, and
  runs for a copy of their own.
- [Sentry triage](sentry-triage.md): what the Sentry analysis skills need to
  know about Honeydo's reports, feedback, and server evidence.
- [App sync](app-sync/README.md): Project Starter's `app-sync` bundle, the sync
  code shared with Groceries: how to define records, and to build the server, the
  phone, and the tests on it.
- [iOS app tooling](ios-app/README.md): Project Starter's `ios-app` bundle,
  with its Swift checks, release commands, Sentry intake and triage, and
  AppTelemetry.
- [Shared VPS deployment](vps-service/README.md): Project Starter's
  `vps-service` bundle, which deploys the server to `knight`.
- [Project Starter foundation](foundation/README.md): shared engineering
  and knowledge search policy.
- [Development workflow](development-workflow.md): this project's setup,
  checks, local server, versions, deployment, and Sentry intake.
- [Git remotes](git-remotes.md): the primary remote and fresh-clone setup.
