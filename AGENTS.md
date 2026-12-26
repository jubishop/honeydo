# Project instructions

<!-- project-starter:begin -->
Project Starter manages this block; add project rules after it. Project rules
take precedence over this block and the foundation pages wherever they differ.

- Keep durable guidance and non-derivable context in [memory](memory/README.md),
  and designs, decisions, and research in [docs](docs/README.md). Before
  non-trivial work or writing memory, search with `bin/knowledge search "term"`
  or `bin/knowledge query "question" --no-rerank`, then read results with
  `bin/knowledge get <path> -l 80`. Markdown sources are authoritative.
- If configured QMD fails, follow `~/AGENTS.md` for a failed knowledge search,
  repairing it as
  [search failures](docs/foundation/knowledge-search.md#search-failures)
  describes.
- Follow the [engineering policy](docs/foundation/engineering-policy.md):
  fewer dependencies, red-green tests for behavior changes, cohesive files and
  pages, checkout-isolated validation, and the latest stable toolchains.
- Run [checks](docs/foundation/engineering-policy.md#checks) by change:
  `bin/check --documents-only` for text, the relevant checks while editing
  code, and `bin/check --full` before merging or releasing production code
  unless an enforced CI gate runs it. Reuse passing results.
- Keep accepted decisions separate from proposals, and keep generated caches
  out of Git. Keep secrets out of public repositories only; a private one may
  commit them.
- Run `bin/setup` after cloning, `bin/doctor` to diagnose setup, and
  `bin/qmd-index` after uncommitted knowledge edits. Managed files listed in
  `.project-starter.json` change only through Project Starter or a recorded
  override with its reason.
<!-- project-starter:end -->

## Project

Honeydo is a native iPhone app where the two people of one household keep task
lists and assign each other tasks, offline-first, with a sync server on the VPS
`knight`. The app in `ios/`, with its own [rules](ios/AGENTS.md) and
[guide](docs/ios-app.md), only opens to an empty list so far, and the server in
`server/` isn't deployed yet. `shared/` defines the tasks both are to sync.
`server/` and `shared/` follow the app's [Swift](ios/AGENTS.md#swift) and
[test](ios/AGENTS.md#tests) rules too. Read the
[product brief](docs/product-brief.md) before product work and the
[architecture](docs/architecture.md) before technical work.

- **Model:** follow [Groceries](https://github.com/jubishop/groceries), its
  sibling app, for whatever these pages leave open, such as structure, checks,
  and release steps.
- **Shared code:** improve the synced bundles, the
  [shared sync code](docs/architecture.md#shared-sync-code--2026-12-25)
  included, in Project Starter, never in this repository's copy.
- **Commands:** the [development workflow](docs/development-workflow.md)
  describes this project's commands. Record new ones there, not here.
- **Mac checks:** run `bin/check --full` on a Mac before every push that
  changes `ios/`, `shared/`, `server/`, or `Packages/`, Markdown aside. Hosted CI
  runs on Linux, which can't check formatting or the app, and the push gate
  refuses such a push without a recorded
  [Swift check](docs/development-workflow.md#swift-checks).
- **Private details:** this repository is public. Keep secrets, such as the app
  key, in `~/.config/honeydo`. Keep household members' names and contact
  details, and their real tasks, out of commits, docs, issues, tests, and
  screenshots.
