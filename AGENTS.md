# Project instructions

<!-- project-starter:begin -->
Project Starter manages this block; add project rules after it. Project rules
take precedence over this block and the foundation pages wherever they differ.

- Keep durable guidance and non-derivable context in [memory](memory/README.md),
  and designs, decisions, and research in [docs](docs/README.md). Before
  non-trivial work or writing memory, look up its topic with
  `bin/knowledge query "question" --no-rerank`, or an exact name with
  `bin/knowledge search "name"`, which finds only pages that hold every word.
  Then read results with `bin/knowledge get <path> -l 80`. Markdown sources are
  authoritative.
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
`knight`. Read the [product brief](docs/product-brief.md) before product work
and the [architecture](docs/architecture.md) before technical work.

- **Code:** the app in `ios/` has its own [rules](ios/AGENTS.md) and
  [guide](docs/ios-app.md). This project's Swift outside it, such as `server/`
  and `shared/`, also follows the app's [Swift](ios/AGENTS.md#swift) and
  [test](ios/AGENTS.md#tests) rules.
- **Model:** follow [Groceries](https://github.com/jubishop/groceries), its
  sibling app, for whatever this repository leaves open, such as structure,
  checks, and release steps.
- **Shared code:** improve the synced bundles, all of `Packages/` included, in
  Project Starter, never through an override here: the owner wants
  [no second copy](docs/architecture.md#shared-sync-code--2026-12-25).
- **Commands:** find and record this project's commands in the
  [development workflow](docs/development-workflow.md), not here.
- **Deployment:** a push to `main` deploys the server. End a commit that changes
  nothing the release or deploy kit holds, such as one to only tooling, with the
  [skip trailers](docs/development-workflow.md#deployment); one of only Markdown
  and `deploySkipPaths` needs none.
- **Mac checks:** run `bin/check --full` on a Mac before every push that
  changes `ios/` or a Swift package, Markdown aside. The push gate requires its
  recorded [Swift check](docs/development-workflow.md#swift-checks), since hosted
  CI runs on Linux, which can't check formatting, the app, or the harness.
- **Private details:** this repository is public. Keep secrets, such as the app
  key, in `~/.config/honeydo`. Keep household members' names and contact
  details, and their real tasks, out of commits, docs, issues, tests, and
  screenshots.
