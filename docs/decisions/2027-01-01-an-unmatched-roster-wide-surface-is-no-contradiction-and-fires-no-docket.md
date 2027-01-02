---
status: accepted
date: 2027-01-01
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "an-unmatched-roster-wide-surface-is-no-contradiction-and-fires-no-docket"
  surfaces:
    - "SPEC.md"
    - "cli/dart/decisions/lib/src/docket.dart"
  obsoletes: []
  updates:
    - "docket-triggers"
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# An unmatched roster-wide surface is no contradiction, and it fires no docket

Without this entry: A later change counts these surfaces as contradictions again, or gives the docket a test of its own, and a register that is clean in CI is due for a docket that no ruling can settle.

## Context and Problem Statement

`docket-triggers` fires a docket at once on a contradiction that `decisions lint` reports, and
`decisions docket` counted every unmatched surface as one. A surface marked `roster:` names a path
in every repository on the roster, so lint reports it as unmatched in any single checkout. A register
that holds one was therefore due for a docket for ever, with a row that no command could clear. On
2027-01-01 the `grid` register listed 13 of them.

`decisions-lint-gate-is-the-vended-register-ci-check` already exempts that class, by a predicate the
force verbs and `decisions new` share. One register was then clean in CI and due for a docket at the
same time.

## Decision Outcome

**A surface marked `roster:` that matches nothing in the checkout is no contradiction: it fires no
docket and takes no row.**

1. **The docket and the gate exempt one class, by one test.** The docket asks the predicate the gate
   asks. A test of its own is rejected, because the two could then give one register two answers.
   Widening the class takes a new entry, as it does for the gate.
2. **What is left out is counted aloud.** The docket says how many surfaces it exempted, so a quiet
   answer does not hide them.
3. **An unmatched surface without the marker is still a contradiction.** It should resolve in this
   checkout, so it is drift that someone can repair.

This updates `docket-triggers`, signal 1: a contradiction reported by lint no longer includes this
class. Its thresholds, its other signals and its scope of one register stand.
`DecisionDocketService` carries the rule, and `SPEC.md` states it under The docket. The entry format
does not change, so entries stay at `register.spec: 1`.

This is wrong if a single checkout comes to resolve a roster-wide surface, or if the count goes
unread while such surfaces match nothing in any repository.

### Consequences

* Good, because a register that the gate calls clean has no contradiction from lint in its docket.
* Good, because a docket that is due names only contradictions someone can settle.
* Bad, because a roster-wide surface that matches in no repository at all is exempt too, and only
  the count hints at it.
