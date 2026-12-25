# Agent Instructions — `decisions`

The register pattern, and memento's reference implementation. This is the ONE
agent doc for this repo; `CLAUDE.md` imports it.

**This repo is PUBLIC.** Adopters clone it to get the format. Keep that in view for every
line you write here: see *Maintainer docs vs. user docs* below.

The product is a **format** — `docs/decisions/`, one markdown file per decision, modelled as a
citation graph with force. Two Dart packages make it mechanical, and neither is required to make
it readable. `SPEC.md` is the normative text; when the code and `SPEC.md` disagree, that is a bug
in one of them, never a difference of opinion.

## Maintainer docs vs. user docs

This file is a **maintainer doc**: how to work *on* this repo. `README.md`,
`SPEC.md`, `templates/` and `schema/` are **user docs**: how to adopt and use the pattern.

Never leak one into the other. An adopter does not care that the extension copies are
test-pinned, and a maintainer does not need the tier table re-explained. This split is an org
decision — `memento-engineering#maintainer-and-user-docs-are-separate` — not a local style
preference.

## Layout, and which copy is the source

| path | what it is |
|---|---|
| `SPEC.md` | the normative format — front matter, force, edges, versioning, the docket |
| `schema/` | JSON Schema for entry front matter and the index/lint results |
| `templates/` | entry, retired-stub (`retired.md`) + rendered-view templates (tier 0 adopts by copying these) |
| `skills/` | **canonical** skill sources — `decide` (write path), `ratify` (docket) |
| `rubrics/` | **canonical** rubric source — `decision-alignment`, the committee lens |
| `docs/decisions/` | this repo's own register — self-hosted |
| `cli/dart/decisions/` | the deterministic engine; no grid dependency |
| `cli/dart/decisions_graph/` | the citation graph as its own package: the Dafny spec with the proofs of its rules, and the Dart generated from it. `decisions` depends on it by path |
| `grid_assets/decisions_grid_assets/` | the tier-2 grid adapter |
| `gc_pack/decisions/` | the Gas City pack — generated skill stubs, a doctor shim over `decisions doctor`, its install page |
| `gc_pack/e2e.sh` | maintainer harness: runs the pack through a real gc, one scenario per claim in the pack README |
| `.github/actions/lint-gate/` | the vended register CI gate: a composite action adopters pin by release tag, running `decisions lint --gate` from the released binary |

Six surfaces are **copies or generated output**. Editing the copy is always wrong: the test
or CI job named beside each one fails, and its generator (`assets install`,
`generate_grid_assets`, `generate_guides`, `generate_graph.sh` or `skills install`) overwrites
the edit:

- `grid_assets/.../extension/station_overlay/claude/skills/**` mirrors `skills/**` byte for byte
  (`decide_skill_test.dart`, `ratify_skill_test.dart`, `asset_pack_test.dart`).
- `grid_assets/.../extension/rubrics/decision-alignment.md` mirrors `rubrics/`
  (`asset_pack_test.dart`).
- `grid_assets/.../lib/src/assets/grid_asset_pack.dart` is generated from the `grid:` block of
  `grid_assets/decisions_grid_assets/pubspec.yaml`. Regenerate with
  `dart run tool/generate_grid_assets.dart`; CI checks it with `--check`.
- `cli/dart/decisions/lib/src/guides.g.dart` is generated from `skills/*/SKILL.md` and is what
  `decisions guide` prints. Regenerate with `dart run tool/generate_guides.dart` from
  `cli/dart/decisions`; `guides_test.dart` fails while it is stale.
- `cli/dart/decisions_graph/lib/src/decision_graph.g.dart` is generated from
  `spec/DecisionGraph.dfy` in the same package by the Dart backend for Dafny in
  `memento-engineering/dafny_dart`. To change how references resolve, how edges are built, what
  force an entry has or how cycles are found, change the spec and its proofs, then run
  `tool/generate_graph.sh` from the repo root: it proves the spec before it writes. It fetches the
  translator at the release tag or commit `pubspec.yaml` pins for `dafny_values`;
  `DAFNY_DART=<checkout>` uses one you already have. No test sees a stale file, because the gate
  has no Dafny: CI's `verified_graph` job does. The package holds nothing hand-written but its
  library file and a few example tests, so the engine's own tests and mutation runs cover
  hand-written code only.
  `cli/dart/decisions/lib/src/graph.dart` is the hand-written adapter over it, and
  `test/graph_agreement_test.dart` there compares the adapter with the hand-written graph kept in
  `test/support/reference_graph.dart`.
- `gc_pack/decisions/skills/**` is `decisions skills install` output, pinned byte for byte by
  `cli/dart/decisions/test/gc_pack_test.dart`. Regenerate from `cli/dart/decisions` with
  `dart run bin/decisions.dart skills install ../../../gc_pack/decisions/skills`. A stub carries
  its skill's `description`, so changing a description in `skills/` means regenerating
  `guides.g.dart` **and** the pack stubs.

## Build & test

Three independently resolved packages, **no workspace** — resolve and gate each one on its own.
`decisions` and the grid adapter are consumed by other repos through git tags, and
`decisions_graph` reaches them through `decisions`, so a red package reaches consumers the moment
a tag is pushed. The Gas City pack is a third surface consumed that way (rigs pin it by the
commit of a `decisions-v` tag), gated by `gc_pack_test.dart` in the CLI package. This is the gate
that stops that:

```bash
cd cli/dart/decisions_graph      && dart pub get && dart analyze && dart test
cd cli/dart/decisions            && dart pub get && dart analyze && dart test
cd grid_assets/decisions_grid_assets && dart pub get && dart analyze && dart test
dart format --output=none --set-exit-if-changed .   # in each package
```

`gc_pack_test.dart` pins the pack's bytes; `gc_pack/e2e.sh` pins what the pack README says gc
does with them. CI's `gc_pack` job runs it against gc 1.5.1 on ubuntu.
`.github/workflows/nightly.yaml` runs the same steps daily against gc's latest release
(`gc-version: latest` on `gc-sandbox-tools`, checked only against that release's checksums file).
A red nightly is a red scheduled run: it blocks nothing and files no issue. `ci.yaml`'s
`revive_nightly` job re-enables the schedule on every push to `main`, because GitHub disables it
after 60 idle days. To run `gc_pack/e2e.sh` locally, point
it at the binaries (each defaults to `PATH`) from the repo root:

```bash
GC_BIN=/path/to/gc BD_BIN=/path/to/bd DOLT_BIN=/path/to/dolt gc_pack/e2e.sh
```

It needs bd 1.3.0 or newer, plus tmux, jq, flock and lsof for `gc init`. `DECISIONS_BIN` is
optional: unset, the script compiles `decisions` from this checkout. It imports the pack as
committed at `HEAD`, so commit pack edits before running it. Everything runs in a temp sandbox
(its own `HOME`, `GC_HOME` and XDG dirs; cities created with `--no-start`), so it never touches
your own gc, supervisor or cities. `E2E_ONLY="s2_rig_level s9_cache_wipe"` runs a subset,
`E2E_VERBOSE=1` prints every scenario's log, and `E2E_KEEP=1` keeps the sandbox.
If a scenario fails because gc changed, fix the README claim it names in the same change.
The pinned gc, bd and dolt versions CI runs, with their sha256s, live only in
`.github/actions/gc-sandbox-tools/action.yml`, which both workflows use.

Each release prints the Gas City pin in its notes: `release.yaml` peels the tag to its commit and
writes the `version = "sha:<commit>"` line with the pack's tree-URL source. Its
`gc_pack_published` job then runs `gc_pack/e2e.sh --published <tag> <sha>` with the release's own
linux-x64 binary: the rig-level scenario against the real GitHub source at that pin, the only
test of the line adopters copy. It needs the network, runs after the release and blocks nothing.
A red run means the published install line is wrong: fix it forward (the pack README or a new
release), never by moving or deleting the tag. To rerun it by hand, from the repo root:

```bash
GC_BIN=... BD_BIN=... DOLT_BIN=... DECISIONS_BIN=/path/to/released/decisions \
  gc_pack/e2e.sh --published decisions-vX.Y.Z "$(git rev-parse 'decisions-vX.Y.Z^{commit}')"
```

The label only names the run, so any commit on GitHub that carries `gc_pack/decisions` can be
checked the same way, released or not.

`release.yaml`'s `register_gate_published` job runs the vended `.github/actions/lint-gate`
action, as an adopter runs it, against this repository's own register with the release just
published. It is the only run of the action against a real release: a pull request cannot prove
it, because no released binary carries a flag that pull request adds. It blocks nothing; a red run
is fixed forward (the action, the register or a new release), never by moving the tag.

Lint this repo's own register — it is self-hosted, so this is a real check, not a demo:

```bash
dart run lunar:lunar decisions lint docs/decisions --repo-root .
```

## Conventions that actually bite

- **Binding-on-write.** Entries are born `status: accepted`. This profile never uses `proposed`.
  If you catch yourself writing a "pending ratification" entry, you have the model wrong.
- **A format change is itself an entry.** The register is self-hosted. Changing `SPEC.md`,
  the schema, or the templates means writing a `docs/decisions/` entry in the same change —
  and if it amends an accepted entry, an `updates:` edge rather than an edit to that entry's body.
- **The body is immutable while the entry is in force; the force block is a cache.** `status`,
  `obsoleted-by` and `updated-by` are written by tooling from the graph. Never hand-write a cached
  back-edge. A retired entry is cut to its stub by `decisions obsolete`, `vacate` or `prune`, never
  by hand in this repository.
- **Omit a section rather than invent content for it.** No manufactured `## Considered Options`
  table. The body template is MADR's `bare-minimal`, deliberately.
- **The format must degrade to grep.** Before adding anything the CLI must parse, ask whether a
  repo with no Dart and no station can still read the register. If not, it does not go in the
  format — it goes in the tooling.
- **Surfaces must resolve from this checkout.** `decisions lint` fails an entry in force whose
  `surfaces` match nothing (a superseded, vacated or rejected entry's may). A decision that governs *other* repos belongs in the org register
  (`memento-engineering`), not here — that is what
  `memento-engineering#org-decisions-live-in-the-org-register` settled.

## Non-interactive shells

`cp`, `mv` and `rm` may be aliased to `-i` and will hang waiting for y/n. Always pass `-f`
(`rm -rf`, `cp -rf`); use `-o BatchMode=yes` for `ssh`/`scp`, `-y` for `apt-get`, and
`HOMEBREW_NO_AUTO_UPDATE=1` for `brew`.

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:46cd31e7 -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.

## Agent Context Profiles

The managed Beads block is task-tracking guidance, not permission to override repository, user, or orchestrator instructions.

- **Conservative (default)**: Use `bd` for task tracking. Do not run git commits, git pushes, or Dolt remote sync unless explicitly asked. At handoff, report changed files, validation, and suggested next commands.
- **Minimal**: Keep tool instruction files as pointers to `bd prime`; use the same conservative git policy unless active instructions say otherwise.
- **Team-maintainer**: Only when the repository explicitly opts in, agents may close beads, run quality gates, commit, and push as part of session close. A current "do not commit" or "do not push" instruction still wins.

## Session Completion

This protocol applies when ending a Beads implementation workflow. It is subordinate to explicit user, repository, and orchestrator instructions.

1. **File issues for remaining work** - Create beads for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **Handle git/sync by active profile**:
   ```bash
   # Conservative/minimal/default: report status and proposed commands; wait for approval.
   git status

   # Team-maintainer opt-in only, unless current instructions forbid it:
   git pull --rebase
   bd dolt push
   git push
   git status
   ```
5. **Hand off** - Summarize changes, validation, issue status, and any blocked sync/commit/push step

**Critical rules:**
- Explicit user or orchestrator instructions override this Beads block.
- Do not commit or push without clear authority from the active profile or the current user request.
- If a required sync or push is blocked, stop and report the exact command and error.
<!-- END BEADS INTEGRATION -->

<!-- BEGIN BEADS CODEX SETUP: generated by bd setup codex -->
## Beads Issue Tracker

Use Beads (`bd`) for durable task tracking in repositories that include it. Use the `beads` skill at `.agents/skills/beads/SKILL.md` (project install) or `~/.agents/skills/beads/SKILL.md` (global install) for Beads workflow guidance, then use the `bd` CLI for issue operations.

### Quick Reference

```bash
bd ready                # Find available work
bd show <id>            # View issue details
bd update <id> --claim  # Claim work
bd close <id>           # Complete work
bd prime                # Refresh Beads context
```

### Rules

- Use `bd` for all task tracking; do not create markdown TODO lists.
- Run `bd prime` when Beads context is missing or stale. Codex 0.129.0+ can load Beads context automatically through native hooks; use `/hooks` to inspect or toggle them.
- Keep persistent project memory in Beads via `bd remember`; do not create ad hoc memory files.

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.
<!-- END BEADS CODEX SETUP -->
