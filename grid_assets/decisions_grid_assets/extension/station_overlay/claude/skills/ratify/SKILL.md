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

### 1. Compute the docket

From the repository root of the register under docket:

```sh
docket_register='docs/decisions'
docket_scratch="$(mktemp -d)"
decisions docket --json --register "$docket_register" --repo-root .
```

The verb computes the signals and the rows. Parse its JSON, never its readable
form. When it refuses, no signal can be trusted: report the refusal and hold no
docket. Without a station, name each other register you have with
`--roster <register-path>`, here and on every command below that takes it.

The later steps read these members:

* `lastDocket`: the `slug` and `date` of the last docket, or null.
* `fires`: whether a signal the verb measured reached its threshold.
* `signals[]`: each signal's value and threshold, or `unavailable` and why.
* `contradictions[]`: each with `ruleId`, `file` and `message`.
* `forceRequests` and `candidates`: each with a `status`, and `rows` when
  `listed`.
* `retiredBodies[]`: each with `file` and `command`.

Only entries of the register under docket are ruled on. Keep every other
register as evidence: a sibling register has exactly the same force.

`retiredBodies` lists each entry with a `retired.body-present` finding. That
entry's force is already ruled, so it fires no docket and takes no row: cut it
with the `decisions prune` command listed with it.

The docket's own entry, whose slug is `docket-<YYYY-MM-DD>`, is the only marker
of the last docket. No other state exists, and none may be introduced. Hold at
most one docket per register per day. When `lastDocket.date` is today, carry the
signals to the next docket.

`$docket_scratch` is scratch and not state: remove it before reporting.

### 2. Add the citation ledger, then decide whether the docket fires

The verb does not read the citation ledger, which is the caller's record of what
`decision-alignment` cited and how it graded. When the caller supplies one, add
it before you decide whether the docket fires. The ledger fires the docket at
five citations of one decision by `decision-alignment` since the last docket
(signal 3), or at one decision the lens graded F for a structural contradiction
(the lens half of signal 1). The last docket is `lastDocket.date`; when
`lastDocket` is null, every citation counts.

The docket fires when `fires` is true or when either ledger signal reaches its
threshold. Never stop on the verb's answer alone while a ledger is still to be
read. When neither holds, say so, hold no docket and write nothing. It does NOT
fire on the calendar, on bead closes, on landings, or on register size alone
below the growth threshold.

Report a signal the verb gives as `unavailable` as `unavailable` on the
worksheet, with its reason, and never as zero. With no ledger, that holds for
signal 3 and for the lens half of signal 1. With one, report those two with the
values the ledger gives. A list the verb gives as `unavailable` has no rows:
report it so, and do not derive it another way.

A docket that fires also lists consolidation candidates (step 3). A candidate is
not a signal: it fires no docket, and no docket is held for one alone.

### 3. Build the worksheet

One row per decision needing a force change, one per consolidation candidate,
and nothing else. Bound the reading: open only entries the signals named, at
most one per row. An entry's file is `<date>-<slug>.md` in its register.

Quote at most one sentence per entry, the first of its `## Decision Outcome`.
Never paste an entry body, and never open an entry no signal named.

For a consolidation row only, this reading bound does not hold for the drafter
and the second agent: each reads the original and every amendment in its group
in full. The worksheet still quotes no entry body.

Contradiction rows come from `contradictions` and from the lens grades in the
ledger, force-request rows from `forceRequests`, and citation rows from the
ledger. The verb counts growth and does not name the new entries: they are the
files of the register whose names carry a date after `lastDocket.date`, or every
entry when `lastDocket` is null. The index carries no date.

Signal 2 can count more requests than `forceRequests` has rows. While a binding
replacement of an entry is pending, the verb lists its `obsolete` command and no
`update` command for it, because that `obsolete` settles the entry's pending
amendments too. Add no row for them.

| row class | signal | proposed disposition | what accepting runs |
|---|---|---|---|
| pending force request | 2 | the force operation the request already authored | the row's `command` alone, against the already-recorded successor |
| contradiction | 1 | a new disposition entry authoring the resolving edge, then its force operation | `decide`, then the force command |
| citation pressure | 3 | affirm, unless the reading shows a real tension | nothing; the docket entry records the affirmation |
| growth | 4 | affirm, or a new disposition entry where a new entry should have carried an edge | nothing, or `decide` then the force command |
| consolidation | none (listed at 5 amendments) | `consolidate into <slug>`: one new entry that restates the current rule and retires what it absorbs | `decide`, a commit, then the force commands in the consolidation order of step 4 |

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

**The candidates.** When the verb fires, they are the rows it lists in
`candidates`, each with its `count` and its `amendments`.

When only the ledger fires, the verb lists none, so find them by this route. A
candidate is an entry in force of the register under docket that five or more
entries in force amend. An amendment in another register counts toward the five.
One the roster cannot resolve is not counted, because its force cannot be read.
From `decisions index --json`, take each `accepted` decision of this register
that five or more `accepted` decisions name in a resolved `updates` edge, and
confirm each one:

```sh
decisions clauses <slug> --register "$docket_register" --json
```

The distinct `source` values of its `rows`, less its `target`, are the
amendments in force, those whose force request is still pending included. Count
only those that `updated-by` in the entry's front matter names, where an
amendment of this register stands without its `<repo>#`: they give the count and
the amending slugs.

The command refuses, with no rows, when it cannot read an amendment. Only then
count by hand: read `updated-by` in the entry's front matter and count the names
whose `status` in the index output is `accepted`.

An authored edge that `updated-by` does not name yet is a pending force request,
which is signal 2, and is not counted.

**The edges.** Which entries an amendment updates, and which entries amend it,
are in the `edges[]` of `decisions index --json`. Under a station, run it with
no positional register, so that it returns the whole roster. Without one, name
the register folders you have:
`decisions index --json docs/decisions <register-path>`. Read the edges of the
amendment for what it updates, and the edges of the other entries for what
amends it. An edge carries `kind`, `resolution` and, when resolved,
`targetRegister` and `targetSlug`.

**The group** is the original and every amendment in force that
`decisions clauses` lists for it. A pending amendment is not counted, but it is
in force and in the group: it takes a fate, and its clauses go into the clause
map, like any other. Each amendment has one of three fates:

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
once, because a committed map is not edited. Fill the last two columns like
this:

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

**An amendment that cannot be resolved.** The verb names it in the row's
`unresolved`, and `decisions clauses` refuses. When only the ledger fires, the
verb gives no such row, and that refusal names the amendment. When the count
without it still reaches five, the entry keeps its row. Make no draft. The row's
`argument` names the unresolved amendment, its disposition carries the slug a
later draft would take, and the row is `deferred` without a ruling.

Nothing is retired before the owner accepts the row. When the row is rejected or
deferred, the draft goes with `$docket_scratch`, and a later docket drafts afresh.

#### Present the worksheet

Present the worksheet as one table with exactly these columns, then STOP and
ask:

| # | decision | signal | evidence | proposed disposition | argument |

`decision` is the canonical `<repo>#<slug>`. `evidence` is literal and never a
paraphrase: the `ruleId` and `file` of a contradiction, the `command` of a force
request, the count or grade the ledger gives, or the growth count.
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

### 4. Apply the accepted rows in this order

Apply pending-force-request rows first, oldest request entry first; then
contradiction and new-decision rows one at a time, each entry written and its
force command run before the next row begins; then consolidation rows, after
every other accepted row.

```sh
decisions obsolete <target-slug> --by <successor-slug> --register "$docket_register" --repo-root .
decisions update <target-slug> --by <successor-slug> --register "$docket_register" --repo-root .
decisions vacate <target-slug> --successor <successor-slug> --register "$docket_register" --repo-root .
```

A force command that refuses writes nothing and says why. Read the refusal and
never work around it.

For a row whose disposition needs a NEW entry, record it with the `decide` skill
before running the force command, with the ruling human in `decision-makers` and
exactly one authored edge to the target. Recording and force command are one
act: do not stop at `decide`'s closing lint until the paired force command has
run.

For a consolidation row only, the new entry authors more than one edge: one
`obsoletes` edge to each entry it retires and one `updates` edge to each entry
that step 3 names.

When a docket has several authored force requests, apply them one row at a time
in the order above, then lint after the final row. Never hand-edit a force cache
to settle a row.

#### The consolidation order

Apply accepted consolidation rows one at a time. If an earlier row retired or
amended the original or one of its amendments, or added an amendment to the
original, the draft no longer covers the group. If an earlier row retired any
other entry the draft updates, the draft amends an entry that is out of force,
and `decisions update` refuses it after the group is already cut. In either case
mark the row `deferred`, record nothing for it and leave it to the next docket.

A pending amendment that the draft covers needs its own ruling first. An accepted
`decisions update` row that settles it leaves the group as drafted, so the
consolidation goes on. When it has no accepted row, defer the consolidation in
the same way, because `decisions obsolete` on the original would settle the
amendment without a ruling. Otherwise:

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
options that `decisions clauses` took.

### 5. Record the docket's own entry, last, and validate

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

Report the register, every signal with its measured value, or `unavailable`,
every worksheet row with its ruling, the docket entry's `<repo>#<slug>`, each
disposition entry with the force operation it paired with, and the lint result.
