---
name: ratify
description: Hold a docket for one decision register - compute the four ratified trigger signals, present a bounded worksheet of the decisions needing a force change with a proposed disposition and its evidence, and record every ruling as an entry plus its force operation.
---

# Hold a docket

A docket is the human-agent force-change event, and the only place this pattern
asks a human for anything. Recording a decision needs no human: decisions bind
on write. Obsoleting, updating, vacating and rejecting need one.

Hold a docket for ONE register, and only when a signal has fired. The signals,
their thresholds and the per-register scope are ratified in
`decisions#docket-triggers`. Never read the whole register to hold a docket:
an unreadable register is the failure mode this event exists to design away.
Every lookup is a command whose JSON you parse; spend your own judgement only
on the argument, which decisions are actually in tension and which way.

Complete the sequence in one turn. Write no entry and run no force command
before the human has ruled on its row.

## Hold in this order

### 1. Read the two commands, never the register

From the repository root of the register under docket:

```sh
docket_register='docs/decisions'
docket_repo="$(basename "$(pwd)")"
docket_date="$(date +%F)"
docket_scratch="$(mktemp -d)"

decisions lint "$docket_register" --repo-root . --json > "$docket_scratch/lint.json"
decisions index --json > "$docket_scratch/index.json"
```

`decisions index --json` with NO positional register argument is load-bearing. Under a
station the composed command resolves the live mounted-substation roster and
returns the union, so a per-register docket still sees cross-repo citations and
unresolved edges. Without a station, pass the register directories you have:
`decisions index --json docs/decisions`.

Parse the JSON of both. Never scrape the prose form of either command.

* Lint carries `valid` and `diagnostics[]`, each with `ruleId`, `file` and
  `message`. A diagnostic's `file` ends in `<date>-<slug>.md`, so its slug
  needs no further lookup.
* Index carries `decisions[]`, each with `originRegister`, `originPath`,
  `slug`, `status`, `surfaces[]` and `edges[]`; each edge with `kind`,
  `reference`, `resolution` and, when resolved, `targetRegister` and
  `targetSlug`.

Only decisions whose `originRegister` is the register under docket may be RULED
on. Keep every other register as evidence: a sibling register has exactly the
same force.

Remove `$docket_scratch` before reporting. It is scratch, not state.

### 2. Find the last docket, the only per-register marker

A docket records itself as an entry whose slug is `docket-<YYYY-MM-DD>`. That
entry is the "since the last docket" marker. No other state exists, and none may
be introduced.

```sh
docket_last="$(grep -Erl --include='*.md' \
  '^[[:space:]]*slug:[[:space:]]*docket-[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]*$' \
  "$docket_register" | sort | tail -1)"
docket_since="$([ -n "$docket_last" ] && basename "$docket_last" | cut -c1-10 || printf '')"
docket_new="$(ls "$docket_register" | awk -v since="$docket_since" \
  '/^[0-9]{4}-[0-9]{2}-[0-9]{2}-.*\.md$/ && substr($0,1,10) > since' | wc -l | tr -d ' ')"
```

An empty `docket_since` means the register has never held a docket: every entry
is new, and `docket_new` counts them all.

Hold at most one docket per register per day. The slug carries the date, so a
second same-day docket would collide on identity; carry its signals to the next
one.

### 3. Compute the four signals

| # | signal | measure | fires at | source |
|---|---|---|---|---|
| 1 | contradiction | lint diagnostics other than `retired.body-present`, plus decisions the `decision-alignment` lens graded F for a structural contradiction | 1, immediately | `diagnostics[]`; the citation ledger |
| 2 | pending force request | an authored `obsoletes` or `updates` edge whose target's force cache was never written | 1, immediately | `force.obsoleted-by`, `force.updated-by`, `force.status` |
| 3 | citation pressure | citations of ONE decision by `decision-alignment` since the last docket | 5 | the citation ledger |
| 4 | growth | entries dated after the last docket | 10 | `docket_new` |

A docket fires when ANY row fires. It does NOT fire on the calendar, on bead
closes, on landings, or on register size alone below the growth threshold.

A docket that fires also lists consolidation candidates (step 4). A candidate is
not a signal: it fires no docket, and no docket is held for one alone.

A `retired.body-present` diagnostic is not a contradiction. That entry's force
is already ruled and only its text is left over, so it fires no docket and takes
no row: cut it with the `decisions prune` command the diagnostic names.

The citation ledger is the caller's input: the station's record of what
`decision-alignment` cited and how it graded. Where the caller supplies none,
report signal 3 and the lens half of signal 1 as `unavailable` on the
worksheet. Never report an unmeasured signal as zero.

If no row fires, say so, hold no docket, and write nothing.

### 4. Build the worksheet

One row per decision needing a force change, one per consolidation candidate,
and nothing else. Bound the reading: open only entries the signals named, at
most one per row, resolved by the slug the index already returned.

```sh
grep -Erl --include='*.md' '^[[:space:]]*slug:[[:space:]]*<slug>[[:space:]]*$' '<originPath>'
```

Quote at most one sentence per entry, the first of its `## Decision Outcome`.
Never paste an entry body, and never open an entry no signal named.

For a consolidation row only, this reading bound does not hold for the drafter
and the second agent: each reads the original and every amendment in its group
in full. The worksheet still quotes no entry body.

| row class | signal | proposed disposition | what accepting runs |
|---|---|---|---|
| pending force request | 2 | the force operation the request already authored | the force command alone, against the already-recorded successor |
| contradiction | 1 | a new disposition entry authoring the resolving edge, then its force operation | `decide`, then the force command |
| citation pressure | 3 | affirm, unless the reading shows a real tension | nothing; the docket entry records the affirmation |
| growth | 4 | affirm, or a new disposition entry where a new entry should have carried an edge | nothing, or `decide` then the force command |
| consolidation | none (listed at 5 amendments) | `consolidate into <slug>`: one new entry that restates the current rule and retires what it absorbs | `decide`, a commit, then the force commands in the consolidation order of step 5 |

A docket NEVER edits an authored field. `obsoletes`, `updates`, `spec`, `slug`,
`bead` and `legacy-id` are written by their author once, and `surfaces` changes
only through `decisions resurface` after a move, never at a docket; a ruling
that changes the graph records a new entry and runs a force command.

#### Consolidation rows

An entry in force keeps the clauses that later entries amended, so a reader has
to open the entry and every amendment to know the rule. Every docket that fires
carries one row for each such entry at the threshold, and the row proposes one
new entry that restates it
(`decisions#a-docket-proposes-one-entry-to-restate-an-entry-with-five-amendments`).

**The candidate** is an entry in force of the register under docket that five or
more entries in force amend. Count the entries its `updated-by` names that are
themselves in force. An amendment in another register counts toward the five. One
the roster cannot resolve is not counted, because its force cannot be read.

The index carries authored edges, not `updated-by`, so find candidates in two
steps. From `index.json`, take each `accepted` decision of this register that
five or more `accepted` decisions name in a resolved `updates` edge. Then have
the CLI read the amendments in force of each one:

```sh
decisions clauses <slug> --register "$docket_register" --json
```

The distinct `source` values of its `rows`, less its `target`, are the
amendments in force: they give the count and the amending slugs. Without a
station, name each other register you have with `--roster <register-path>`.

The command refuses, with no rows, when it cannot read an amendment. Only then
count by hand: read `updated-by` in the entry's front matter and count the names
whose `status` in the index is `accepted`.

An authored edge that `updated-by` does not name yet is a pending force request,
which is signal 2, and is not counted.

**The group** is the original and every amendment in force its `updated-by`
names. Each amendment has one of three fates:

* **Shared: stays in force.** It also updates another entry in force, inside the
  group or outside it, or an entry in force outside the group amends it.
* **In another register: stays in force.** It is treated as shared, whatever else
  it updates. This docket never retires it and runs no force command on it.
* **Every other amendment: retired with the original.**

When you decide what is shared, an edge end the roster cannot resolve counts as
in force.

**The new entry** restates the current rule, including what each amendment that
stays in force says about the original. It authors:

* one `obsoletes` edge to each entry it retires;
* one `updates` edge to each amendment that stays in force;
* one `updates` edge to each entry in force that the original itself updates, so
  that those amendments do not lapse with it. Leave one out only when the clause
  map drops every clause of the original that amends that entry.

An edge to an entry of another register is written `<repo>#<slug>`. It is a
pending force request there, and that register's own docket rules on it.

**The draft.** One agent drafts the entry, starting from the clause list, as the
table the command prints without `--json`:

```sh
decisions clauses <slug> --register "$docket_register"
```

The draft is a file in `$docket_scratch`, never in the register, until its row is
accepted. It holds the title, the surfaces, the edges and the body, and the body
holds the filled table under `## Clause map`. Keep every printed row exactly
once: `decisions obsolete` refuses a map that misses a clause, and a committed
map is not edited. Fill the last two columns like this:

* A clause of an entry being retired is `carried`, naming the clause of the new
  entry that restates it, or `dropped`, with the reason.
* Every clause of an amendment that stays in force takes `stays`, whether or not
  the new entry restates it, because its own entry goes on binding. When the new
  entry restates it, `where or why` names the restating clause; otherwise the
  cell is empty.

**The second reading.** Give a second agent the originals and the draft, and not
the drafter's reasoning. It checks that each `carried` clause still means the
same, that each `stays` clause whose row names a restating clause is restated
with the same meaning, and that each `dropped` clause has a true reason. Its
findings go in the row's `argument` column.

**An amendment that cannot be resolved.** `decisions clauses` then prints no rows
and names the amendment on standard error. When the hand count still reaches
five, the entry keeps its row. Make no draft. The row's `argument` names the
unresolved amendment, its disposition carries the slug a later draft would take,
and the row is `deferred` without a ruling.

Nothing is retired before the owner accepts the row. When the row is rejected or
deferred, the draft goes with `$docket_scratch`, and a later docket drafts afresh.

#### Present the worksheet

Present the worksheet as one table with exactly these columns, then STOP and
ask:

| # | decision | signal | evidence | proposed disposition | argument |

`decision` is the canonical `<repo>#<slug>`. `evidence` is the literal `ruleId`
plus `file`, or the index field, that produced the row, never a paraphrase.
`argument` is one sentence: which way the tension resolves and why.
`proposed disposition` is exactly one of `obsolete by <slug>`,
`update by <slug>`, `vacate with <slug>`, `consolidate into <slug>`, `reject` or
`affirm`.

For a consolidation row, `signal` is `none (listed at 5 amendments)` and
`evidence` is the count and the amending slugs, nothing else. For a consolidation
row only, `argument` holds more than its one sentence: after it come the path of
the draft and the second agent's findings, or `no findings`.

The human rules per row, `accept <n>` or `reject <n>`. There is no default and
no batch accept. A row left unruled is `deferred` and carried to the next
docket.

### 5. Apply the accepted rows in this order

Apply pending-force-request rows first, oldest request entry first; then
contradiction and new-decision rows one at a time, each entry written and its
force command run before the next row begins; then consolidation rows, after
every other accepted row.

```sh
decisions obsolete <target-slug> --by <successor-slug> --register "$docket_register" --repo-root .
decisions update <target-slug> --by <successor-slug> --register "$docket_register" --repo-root .
decisions vacate <target-slug> --successor <successor-slug> --register "$docket_register" --repo-root .
```

Honour what the force commands enforce, and never work around them:

* The target must currently be `accepted`; the successor must be a distinct,
  binding entry.
* `obsolete` requires the successor be the SOLE entry authoring an `obsoletes`
  edge to the target; `update` requires the successor author an `updates` edge.
* `vacate` requires a concrete successor slug. Never `none`: record a decision
  stating that no rule governs the surface and pass its slug.
* `obsolete` and `vacate` also cut the target: its title and body become a stub
  that names the successor. Both refuse until the target's text is committed at
  `HEAD`. Commit the entry, then rerun the command.
* A successor in ANOTHER register is spelled `<repo>#<slug>` and resolves
  through the roster — the composed register resolver, or repeatable
  `--roster <register-path>` options. The named entry must exist there and
  author the matching edge back, or the command refuses.

For a row whose disposition needs a NEW entry, record it with the `decide` skill
before running the force command, with the ruling human in `decision-makers` and
exactly one authored edge to the target. Between those two acts the register is
transiently dirty by exactly the target's `force.*` rules; that is why they are
one act. Do not stop at `decide`'s closing lint until the paired force command
has run.

For a consolidation row only, the new entry authors more than one edge: one
`obsoletes` edge to each entry it retires and one `updates` edge to each entry
that step 4 names.

Every force command lints the full candidate register exactly once, but refuses
only non-exempt diagnostics on the entries the operation touches: its target or
successor. A refusal names each dirty touched entry by its original
repo-root-relative path and sorted rule ids:
`candidate register is not clean: <path> [<rule, ...>]; <path> [<rule, ...>]`.
Unrelated lint findings remain in place and do not block the operation.

The target slug is positional. `obsolete` and `update` take the successor with
`--by`; `vacate` takes it with `--successor`. When a docket has multiple authored
force requests, apply them one row at a time in the order above, then lint after
the final row. Never hand-edit a force cache to settle a row.

#### The consolidation order

Apply accepted consolidation rows one at a time. If an earlier row retired or
amended the original or one of its amendments, or added an amendment to the
original, the draft no longer covers the group. If an earlier row retired any
other entry the draft updates, the draft amends an entry that is out of force,
and `decisions update` refuses it after the group is already cut. In either case
mark the row `deferred`, record nothing for it and leave it to the next docket.
Otherwise:

1. Record the draft with the `decide` skill, with the owner in `decision-makers`,
   and commit it. Run its `next:` lines in the order below, not as printed, and
   leave out each one for another register.
2. Run `decisions obsolete` on the original first, while its amendments' texts can
   still be read.
3. Run `decisions obsolete` on each amendment to be retired.
4. Run `decisions update` on each shared amendment of this register.
5. Run `decisions update` on each other entry of this register that the new entry
   updates because the original did.

Run no force command on an entry of another register.

Without a station, give each of these commands the `--roster <register-path>`
options that `decisions clauses` took. `decisions obsolete` reads the original's
amendments again to check the clause map, and refuses when it cannot read one.

### 6. Record the docket's own entry, last, and validate

Write ONE docket entry per docket, after every accepted row has been applied,
and write it even when every row was rejected. A docket that leaves no entry
leaves no marker, and the same signals fire forever.

Record it with the `decide` skill, with these values fixed:

```yaml
---
status: accepted
date: {YYYY-MM-DD}
decision-makers:
  - "{the ruling human}"
  - "{the agent seat that held the docket}"
consulted: []
informed: []
register:
  spec: 1
  slug: docket-{YYYY-MM-DD}
  surfaces:
    - "docs/decisions/**"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: {minted decision bead id or null}
  legacy-id: null
---

# Docket {YYYY-MM-DD} for the {repo} register

## Context and Problem Statement

{Which signals fired, each with its measured value against its threshold, and
which were unavailable.}

## Decision Outcome

| row | decision | signal | disposition | ruling |
|---|---|---|---|---|
| {n} | {repo#slug} | {1-4, or none (listed at 5 amendments)} | {the proposed disposition} | {accepted, rejected or deferred} |

{One sentence per accepted row: the argument the human ruled on.}

### Consequences

* Good, because {what the rulings settled}.
* Bad, because {what they cost}.
```

The docket entry authors no edges; the disposition entries carry them.

Then, from the repository root:

```sh
decisions lint docs/decisions --repo-root .
```

Require exit code 0 and a clean result. If it fails, run the force command the
failing rule names; never weaken an entry or hand-write a cached back-edge to
silence a diagnostic. A `retired.body-present` finding is settled the same way,
with the `decisions prune` command it names; it needs no ruling.

Report the register, every signal with its measured value, every worksheet row
with its ruling, the docket entry's `<repo>#<slug>`, each disposition entry with
the force operation it paired with, and the lint result.
