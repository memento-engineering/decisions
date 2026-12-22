---
status: accepted
date: 2026-12-22
decision-makers:
  - "nico"
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "a-reading-verb-reports-a-dangling-local-edge-and-refuses-an-ambiguous-register"
  surfaces:
    - "cli/dart/decisions/lib/src/graph.dart"
    - "cli/dart/decisions/lib/src/register_union.dart"
    - "cli/dart/decisions/lib/src/index.dart"
    - "cli/dart/decisions/lib/src/register_read.dart"
    - "cli/dart/decisions/lib/src/search_command.dart"
    - "cli/dart/decisions/lib/src/index_command.dart"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: "dec-tzi"
  legacy-id: null
---

# decisions search and index report a dangling local edge and refuse an ambiguous register

## Context and Problem Statement

`decisions search` and `decisions index` are how an agent finds precedent before it acts. On
2026-12-22 both were run over the grid's register under a slug limit lower than the one it is
written for. The entries over the limit were reported and dropped, as
`a-registers-slug-limit-is-a-caller-setting-80-by-default` rules, and then the first edge that
named one of them ended the run in an unhandled exception. No decision of any register in the run
was returned.

A missing register directory, two entries of one name and an entry of an unsupported spec ended
both verbs the same way. `cross-register-force-edges` rules that an edge into a register the reader
cannot see is unresolvable and not wrong. No entry said what these two verbs do with a local edge
whose target is absent, or which failures still stop their read.

## Considered Options

* Report a dangling local edge, and refuse a register that is ambiguous or was never read.
* Refuse every register whose local edges do not all resolve.
* Skip a register that cannot be read and answer from the others.

## Decision Outcome

**`decisions search` and `decisions index` report a local edge they cannot resolve and answer from
every entry they could read; they refuse the whole run when a register is ambiguous or could not
be read.**

1. **A missing target degrades the answer.** Every other entry is still readable, so the entry that
   authored the edge stays in the answer and the unresolved reference is reported as a diagnostic.
   Like a malformed entry, it does not change the exit code of either verb.
2. **An ambiguous name stops the run.** When two entries or two registers claim one name, no answer
   to what a reference means is right, so both verbs refuse.
3. **A register given to either verb is never skipped.** An answer without it would read as an
   answer about a register that was never read. A missing directory and an unsupported spec are
   therefore refusals of these two verbs.
4. **The index keeps the edge.** An index lists the edges an entry authors, so an unresolved local
   edge stays listed as dangling, in the shape an unresolved cross-register edge already has.
   Leaving it out would hide an authored relation from a reader of the edges.
5. **No other reader changes.** Lint still reports a missing register, an ambiguous reference and a
   dangling local edge as findings, and `decisions-lint-gate-is-the-vended-register-ci-check` still
   governs its contract. The advisory roster still skips a register it cannot read. This entry
   gives `decisions render` and the verbs that write force no licence to degrade: a force verb that
   worked from a graph with a missing edge could record the wrong force.

Refusing every dangling edge is rejected because one bad entry would hide every decision in every
register of the run. Skipping an unread register is rejected by ruling 3.

`DecisionRegisterUnion`, which only these two verbs read through, carries rulings 1 to 3, and
`DecisionIndex` carries ruling 4. A refusal follows
`every-verb-prints-refusals-and-errors-on-stderr-and-results-on-stdout`. This amends no entry:
`cross-register-force-edges` rules on edges into other registers, and ruling 5 leaves lint as it
is. Entries stay at `register.spec: 1`, and the index output schema does not change.

This is wrong if search or index comes to derive force from the union, or if callers act on a
degraded answer as if it were complete because the diagnostics go unread.

### Consequences

* Good, because one bad entry no longer hides the rest of its register, or the other registers.
* Good, because a script can tell a refused run from an empty answer by its exit code.
* Bad, because a degraded run exits `0`, so a caller that ignores diagnostics can miss a decision
  whose entry did not parse.
