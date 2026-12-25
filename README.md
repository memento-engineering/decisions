# decisions

The decision-register pattern, packaged so any repo can adopt it — and memento's reference
implementation.

A register is a directory of markdown files under `docs/decisions/`, one file per decision,
modelled as **a citation graph with force** rather than a document tree. Consolidated `ADR`-style
documents are rendered views over the graph, not destinations.

The entry format is a **[MADR](https://github.com/adr/madr) 4.0 profile** — MADR's vocabulary,
sections and status values, plus a `register:` block carrying the machine-readable layer MADR
deliberately does not provide (typed supersession edges, governed surfaces, a format version).
Our files are valid MADR; MADR files are not necessarily valid here.

The format **degrades to grep**: a repo with no tooling, no Dart and no station adopts the pattern
by copying `templates/` and writing files.

| | |
|---|---|
| [`SPEC.md`](SPEC.md) | the format — front matter, force, edges, versioning, the docket |
| `schema/` | JSON Schema for entry front matter and machine-readable output |
| `templates/` | entry, retired-stub (`retired.md`) and rendered-view templates, and a starter `STYLE.md` |
| `skills/` | the judgement half — language-neutral markdown |
| `rubrics/` | `decision-alignment`, the committee lens |
| `docs/decisions/` | this repo's own register (self-hosted) |
| `cli/dart/` | the deterministic engine — no grid dependency |
| `grid_assets/` | the grid adapter — installs skills, vends the rubric, composes `<station> decisions` |
| `gc_pack/` | the Gas City pack — skill stubs and a doctor check over the `decisions` binary |

## Tiers

| Tier | What you get | Needs |
|---|---|---|
| 0 — prose | format, templates, a greppable register, skills as plain markdown | nothing |
| 1 — CLI | `decisions lint / index / search / docket / new / update / obsolete / vacate / clauses / prune / resurface / render`, `prime / guide / skills` for agents, `doctor`; readable text out, JSON on request | the [`decisions` binary](#install-the-cli), or any ecosystem impl |
| 2 — grid | overlay-installed skills, the committee lens, roster-wide cross-repo index and search, decision beads | a station |

The [Gas City pack](#install-in-gas-city) is a way to deliver tier 1 to a Gas City rig's agents,
not a tier of its own.

## Install the CLI

Every `decisions-v<version>` [release](https://github.com/memento-engineering/decisions/releases)
attaches prebuilt binaries for macOS (Apple silicon) and Linux (x64, arm64). They need no Dart
toolchain.

With Homebrew, which carries stable releases only:

```sh
brew install memento-engineering/tap/decisions
```

Or pin an exact version by download and checksum, which is what CI should do:

```sh
version=0.4.0
target=linux-x64   # or linux-arm64, macos-arm64
base="https://github.com/memento-engineering/decisions/releases/download/decisions-v$version"
curl -fsSLO "$base/decisions-$version-$target"
curl -fsSL "$base/SHA256SUMS" | grep " decisions-$version-$target\$" | sha256sum -c -
install -m 0755 "decisions-$version-$target" /usr/local/bin/decisions
```

On macOS, use `shasum -a 256 -c -` in place of `sha256sum -c -`. Prereleases (`0.4.0-rc.1`) are
downloaded the same way.

`decisions --version` names the version and the spec range the binary reads and writes:

```text
decisions 0.4.0 (reads spec <= 1, writes spec 1)
```

Exit codes are `0` for success, `1` for lint findings or a refused mutation, and `64` for a
malformed invocation. `decisions lint docs/decisions` is therefore a CI gate on its own.
`decisions lint --gate` is the same check with one exemption, an unmatched surface marked
[`roster:`](SPEC.md#edges--authored-versus-cached);
[Gate the register in CI](gc_pack/decisions/README.md#gate-the-register-in-ci) gives
the job to copy. A verb's
result — lint's findings included — goes to standard output; a refusal, an error or a usage
error goes to standard error, so a script can read standard output without filtering it. Help
you ask for (`--help`, `decisions help <verb>`) is a result: it goes to standard output and exits
`0`. `obsolete`, `update` and `vacate` refuse a missing target or successor with exit `1`, not
`64`. `prune` refuses a missing slug or `--all`, and `resurface` a missing `--from` or `--to`, the
same way.

Elsewhere — Intel Macs, Windows — run the same engine with the Dart SDK:

```sh
dart pub global activate --source git https://github.com/memento-engineering/decisions \
  --git-path cli/dart/decisions --git-ref decisions-v0.4.0
```

## Install in Gas City

A Gas City rig gets the `decide` and `ratify` skills, and a `decisions:binary` doctor check, by
importing the pack at [`gc_pack/decisions/`](gc_pack/decisions). Install the binary first; the
pack never installs it. [`gc_pack/decisions/README.md`](gc_pack/decisions/README.md) is the
install page: pinning, rig and city imports, upgrading, and the doctor check.

## Teach your agent the register

The binary carries the `decide` and `ratify` skills, so the instructions an agent follows always
match the engine that lints its work. These verbs arrive in 0.4.0; a 0.3.0 binary rejects them
as unknown commands. One line in `AGENTS.md` is enough:

```markdown
This repo keeps a decision register in `docs/decisions/`: run `decisions prime` before deciding or changing anything.
```

- `decisions prime` — a short orientation: the register, whether it has a `STYLE.md`, each verb
  and when to reach for it.
- `decisions guide [topic]` — lists the guides, or prints one (`decide`, `ratify`) followed by
  the register's `STYLE.md` when it has one.
- `decisions skills install <dir>` — optional, for agents that load skills from a directory:
  writes `<dir>/<name>/SKILL.md` stubs that run `decisions guide <name>`. Rerunning overwrites
  earlier stubs and refuses to touch any other file. In a Gas City rig, import the
  [pack](#install-in-gas-city) instead:

  ```sh
  decisions skills install .claude/skills
  ```

For your register's prose style, copy [`templates/STYLE.md`](templates/STYLE.md) to
`docs/decisions/STYLE.md` and edit it. It covers voice, titles and length, never the format; the
engine does not read it as an entry ([`SPEC.md`](SPEC.md#register-documents-and-the-style-guide)).

## Search for precedent

Ask what already governs the work before acting. The bare tier searches the local register without
a station:

```sh
decisions search publish prerelease
# or, when composed by lunar
lunar decisions search publish prerelease
```

The grid tier runs the same reader over every mounted register in the fresh roster:

```sh
<station> decisions search publish prerelease
```

Search splits the query on whitespace and matches when **any** term is a case-insensitive
substring of a decision's title, slug or body, in that field precedence. Results are deliberately
unranked and sort by register then slug, so the same union produces the same citation order. A
migrated entry without a level-one ATX title remains searchable by slug and body.

Filters narrow the lexical matches. Repeat a filter for alternatives within that category;
different categories intersect:

```sh
decisions search --status accepted --decision-maker nico \
  --date-from 2026-09-01 --date-through 2026-09-30 \
  --slug prerelease-rungs-are-dev-beta-rc-and-rc-is-human-only \
  --surface memento-engineering/engineering.memento/power_station/AGENTS.md \
  --updates agents-publish-prereleases-humans-promote-to-stable publish prerelease
```

The repeatable filters are `--status`, `--decision-maker`, `--slug`, `--surface`, `--obsoletes`,
`--updates`, `--obsoleted-by` and `--updated-by`; the two date bounds are single and inclusive.
Slugs and edge references compare exactly, decision-maker names compare case-insensitively and
exactly, and `--surface` takes a roster-qualified path matched against the authored surface globs.
Status selectors are ergonomic aliases over the unchanged MADR values:

| `--status` | raw hit `status` |
|---|---|
| `accepted` | `accepted` |
| `obsoleted` | `superseded by <slug>` |
| `vacated` | `deprecated` |
| `rejected` | `rejected` |

Add `--json` for newline-delimited JSON: one schema-1 hit object per line, with exactly `spec`,
`slug`, `register`, `path`, `status`, `date`, `field` and `snippet`. There is no wrapper and never
an all-register dump. Snippets contain one matching line and are at most 160 characters, counting
leading and trailing ellipses. Parse diagnostics go to standard error, so incomplete coverage is
not mistaken for a clean zero-hit result.

## Record a decision

`decisions new` writes one entry and does every mechanical step for you: it checks the slug's
shape and that no entry already holds it, requires the body's `Context and Problem Statement` and
`Decision Outcome` sections, writes the birth values (`accepted`, empty caches), quotes the front
matter, and lints the register with the new entry in it before writing anything. A refusal exits
`1` and leaves the register untouched.

```sh
decisions new agents-never-watch-files \
  --title 'Agents never watch files' \
  --binds 'A later change adds a watcher back, and two owners react to one edit' \
  --surface 'lib/src/watch/**' --decision-maker nico --decision-maker agent \
  --updates no-file-watching --body body.md      # or --body - to read stdin
```

`--binds` says what a later change would get wrong without this entry. It is required, and a blank
value is a usage error. The answer becomes the first paragraph after the H1, as
`Without this entry: <text>`, so a reviewer sees it in the diff.

Just before it writes, it prints the entries in force that already cover the draft: first those that
govern the same surfaces, then those with a similar title, one `<repo>#<slug>` and title per line.
It looks in every register `decisions search` reads, or in those you name with `--roster`, and in
the one you are writing to. Read them before you go on. When one already covers your decision, do
not delete the entry you just wrote: it already binds, so bring both to a docket. The matches never
stop the write, ask a question or change the exit code; when the existing entries cannot be read,
one line on stderr says so.

After any matches, it prints the written path, the entry's `<repo>#<slug>` handle, and one `next:`
line per authored edge naming the force verb that writes the target's cache — `decisions update
no-file-watching --by agents-never-watch-files` — because publishing a successor and changing its
predecessor are separate acts. What to record, which surfaces it governs and who decided stay with
you; the `decide` skill covers that judgement.

## Re-point surfaces after a move

When a restructure moves files that entries govern, re-point their surfaces in the same
commit:

```sh
decisions resurface --from 'lib/src/watch/**' --to 'lib/src/fs/watch/**'
```

It rewrites that glob in every entry that carries it, or only in the entries you name
with `--entry <slug>`, prints each rewritten slug, and changes nothing else in the file.
A move is not a decision, so no entry is written. It refuses, writing nothing, when no
entry carries `--from`, when `--to` matches nothing in the checkout, or when the rewrite
would leave a rewritten entry with a lint finding it did not have.

## Retire an entry

An entry that is superseded, vacated or rejected keeps its file, slug and front matter, but not its
text: a grep that matched the old title would print a withdrawn rule with no sign that it was
withdrawn. Its title and body are replaced by a stub that names what to read instead and the
command that shows the original:

```markdown
# Retired: superseded by agents-never-watch-files

Not in force. Read agents-never-watch-files instead.
Original text: `git log -p -- docs/decisions/2026-08-30-no-file-watching.md`
```

`decisions obsolete` and `decisions vacate` write the stub in the same write as the force change.
Commit the entry first: they refuse to cut text that `HEAD` does not hold as it stands.

An entry that restates another together with its amendments can carry a `## Clause map`: a table
that says what became of each of their clauses. `decisions clauses <slug>` prints the table to fill
in before you record the restating entry, and `decisions obsolete` refuses while any clause has no
row. [The clause map](SPEC.md#the-clause-map) has the columns and the rules.

`decisions lint` reports a retired entry that still has its text as `retired.body-present`. For
entries retired before this rule, cut them with `prune`:

```sh
decisions prune no-file-watching                          # one entry
decisions prune old-rule --successor no-rule-governs      # a vacated one: name what replaced it
decisions prune --all                                     # every superseded and rejected entry
```

`--all` cuts everything or nothing: a vacated entry stops it until you cut that entry by itself.

`decisions docket` says whether a docket, the review where a person rules on retiring or amending
entries, is due, and lists its rows. A signal it could not measure reads `unavailable`, never zero.
It writes nothing and exits `0` whether or not a docket is due.

## What is ours

Borrowed deliberately: MADR's vocabulary, sections, path and status values (MIT/CC0); the IETF's
`Obsoletes`/`Updates` distinction.

Ours, because nothing in the ecosystem does it — **binding-on-write with a docket** (every ADR tool
assumes proposed → review → accepted), **cross-repo union over a live roster**, and **decisions
linked to the work graph**.

## Status

The format is settled at spec 1 and self-hosted in [`docs/decisions/`](docs/decisions).

All three tiers are built. Tier 0 works today by copying `templates/`. Tier 1 is the Dart engine
in [`cli/dart/decisions/`](cli/dart/decisions): `lint`, `index`, `search`, `docket`, `new`,
`update`, `obsolete`, `vacate`, `clauses`, `prune` and `resurface` work the register; `render`
writes its lineage views; `prime`, `guide` and `skills` teach an agent to use it; `doctor` checks
that the binary can work this register. Tier 2 is
[`grid_assets/decisions_grid_assets/`](grid_assets/decisions_grid_assets), which installs the
`decide` and `ratify` skills, vends the `decision-alignment` rubric, and composes a
`<station> decisions` command over a live roster.

Tier 1 also ships as [prebuilt binaries](#install-the-cli). Neither Dart package is published to
pub.dev yet (`publish_to: none`); consume them by git ref, or vendor `cli/dart/decisions` directly.
A tier-1 implementation in another ecosystem is unbuilt — the format is specified so that it does
not have to be Dart.
