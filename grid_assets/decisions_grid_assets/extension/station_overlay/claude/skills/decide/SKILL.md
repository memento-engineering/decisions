---
name: decide
description: Use when a person has explicitly ruled on something or asked for it to be recorded, or when a decision sets a lasting rule that later agents must comply with or be graded against, which would be wrong to change without a ruling. Records it in the decision register - choose the narrowest governed surfaces, honest authorship and the right edge, then write the entry with decisions new. Not for build plans, instructions from a person to build something, configuration within rules that already exist, ticket or work-item contents, or routine naming or placement inside the change at hand, unless a person explicitly asks for a record. Not for changing an existing decision's force; that is the ratify skill.
---

# Record a decision

Record a decision promptly once one of two cases holds: a person has explicitly
ruled on something or asked for it to be recorded, or the decision is a lasting
rule that later agents must comply with or be graded against, which would be
wrong to change without a ruling. Do not record build plans, instructions from a
person to build something, configuration within rules that already exist, ticket
or work-item contents, or routine naming or placement inside the change at hand,
unless a person explicitly asks for a record.

Recording does not reopen the choice. `decisions new` owns the mechanics (slug
shape and collisions, birth values, the body floor, first-write lint); this
guide is the judgement it cannot check. Run every command here from the
repository root: the path listing is relative to the working directory, and
`decisions new` writes to `docs/decisions` under it.

## When an entry is warranted

Record an entry in either of these cases:

- A person has explicitly ruled on something or asked for it to be recorded.
- A decision sets a lasting rule that later agents must comply with or be
  graded against, and that would be wrong to change without a ruling. An agent
  may record one without a person's ruling.

Do not record:

- build plans;
- instructions from a person to build something;
- configuration within rules that already exist;
- ticket or work-item contents;
- routine naming or placement inside the change at hand.

A ruling settles a question that later work is held to. An instruction to build
says what to make now, and is not a ruling merely because a person gave it. When
an instruction also states a lasting rule, record that rule alone, not the
instruction. When a person explicitly asks for something to be recorded, the
first case applies and the exclusions do not override it.

Run `decisions search <terms>` first, and when the register already holds the
decision, cite it as `repo#slug` instead of recording it twice.

## Surfaces: the narrowest that govern

Take the touched paths as evidence, not as the answer:
`{ git diff --name-only --relative HEAD; git ls-files --others --exclude-standard; } | sort -u`
(or `git diff-tree --no-commit-id --name-only -r HEAD` for a committed call).
Use an exact path when the decision governs one file, and the narrowest existing
directory glob (`lib/src/router/**`) only when it governs present and future
files there; never a catch-all. For a deleted path, name the surviving parent.
Leave out unrelated files, and the entry itself unless the decision is about the
register. Every surface must resolve in this checkout.

When that evidence lists nothing, or only the new entry, the decision governs
work not yet done, and empty evidence is not an empty answer: name the paths
its `## Decision Outcome` will govern, by the same rules, each resolving in
this checkout. A governed path that does not exist yet is named by its nearest
existing parent, as a deleted path is. Never fall back to the entry itself
unless the decision is about the register.

## Authorship, honestly

`--decision-maker` names whoever actually made the call: a human ruling names
the human, an autonomous call the agent seat, a joint call both. `--consulted`
is only who gave input, `--informed` only who was told; omit rather than invent.

## Edges

Read every entry you consider for an edge, then pick one meaning:

| Flag | Use |
|---|---|
| `--obsoletes` | The new entry replaces the named decision entirely. Its Context states what that decision ruled and why it is replaced, because the old text leaves the working tree. |
| `--updates` | The new entry amends the named decision, which stays in force. |
| neither | The prior entry was only cited, influenced the call, or is unchanged. |

Do not add an edge to make the graph look complete.

## Prose

The title is declarative: it states the decision, not the topic. The body has
`## Context and Problem Statement`, `## Decision Outcome` and `### Consequences`
(`* Good, because ...`, `* Bad, because ...`). Add `## Considered Options` only
when options were genuinely weighed, and `### Confirmation` only for a concrete
check: omit a section rather than invent content for it. Cite related decisions
as `repo#slug`. When the register has a `STYLE.md`, follow it:
`decisions guide decide` prints it below this guide. It governs the body, never
the front matter.

## Decision bead, only where beads resolves

When `command -v bd && bd where --json` succeeds, mint before citing:
`bd create "<title>" --type decision --silent`, confirm it with
`bd show <id> --json`, and pass `--bead <id>`. Otherwise omit `--bead`; the slug alone is a
conformant identity. Never install beads or guess an id.

## Write, then finish the edges

```sh
decisions new <slug> --title "<title>" --body body.md \
  --surface <path> --decision-maker <name> [--updates <slug>] [--bead <id>]
```

`--body -` reads stdin; `decisions new --help` has the rest. A refusal writes
nothing: fix what it names, never weaken surfaces or authored facts to silence
it. On success, run every printed `next:` line exactly as printed; it writes the
cached back-edge for the edge you authored. Never hand-write `status`,
`obsoleted-by` or `updated-by`, and run no other force verb unless the
decision-maker ruled that force change (that is `ratify`). Once every `next:`
line has run, finish with `decisions lint docs/decisions --repo-root . --json`.
It lints the whole register; read it by touched entry, as the force verbs do
(decisions#force-mutations-scope-cleanliness-to-touched-entries). You pass when
no diagnostic's `file` is the new entry or the target of an edge it authored;
fix any that is, as you fix a refusal. Any other diagnostic is not yours, and a
non-zero exit caused only by those is expected: never edit an unrelated entry,
or change a surface or an authored fact, to silence one. Report their count by
`ruleId` (a `force.updated-by` or `force.obsoleted-by` on another entry is a
pending force request, `ratify`'s signal 2), then the path, the `repo#slug`
handle, the bead or trackerless status, and the surfaces.

## Without the decisions binary

Install it (`brew install memento-engineering/tap/decisions`, or a pinned
release download from github.com/memento-engineering/decisions/releases), or
write the entry by hand from that repository's `templates/decision.md` and
`SPEC.md`: `docs/decisions/YYYY-MM-DD-<slug>.md`, `status: accepted`, cached
fields at birth values (`obsoleted-by: null`, `updated-by: []`), never `proposed`.
