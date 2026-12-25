---
status: accepted
date: 2026-12-25
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-docket-names-what-it-could-not-measure-and-exits-0-when-one-is-due"
  surfaces:
    - "schema/docket-result.schema.json"
    - "cli/dart/decisions/lib/src/docket.dart"
    - "cli/dart/decisions/lib/src/docket_command.dart"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# decisions docket names what it could not measure, and exits 0 when a docket is due

Without this entry: A later change prints an unmeasured signal as zero, or makes a due docket a failing exit, and an agent then skips a docket that is due or a script stops on a good answer.

## Context and Problem Statement

The `ratify` skill has an agent compute a docket by hand: it runs two verbs, joins their output,
counts files and works out four signals. Each agent does it a little differently. Nothing says what
the answer is when part of the register cannot be read, so a signal nobody measured can pass for one
that is quiet.

`docket-triggers` sets the signals and their thresholds, and
`a-docket-proposes-one-entry-to-restate-an-entry-with-five-amendments` sets the consolidation row.
`a-reading-verb-reports-a-dangling-local-edge-and-refuses-an-ambiguous-register` rules on a register
that is readable only in part, but for search and index alone. `decisions docket` now computes the
signals and the rows, and the skill and scripts need to know what its answer means.

## Decision Outcome

**`decisions docket` reports each signal as measured, or as unavailable with the reason, and
succeeds whether or not a docket is due.**

1. **A due docket is an answer and not a failure.** The verb exits 0 when a docket fires and when it
   does not, and the result says which. It exits 1 only when the register is refused, and 64 when
   the invocation is malformed.
2. **An ambiguous or unread register is refused.** A missing register, a file that cannot be read, a
   name that two entries claim and an unsupported spec each stop the run with no result. No signal
   read from such a register can be trusted, so none of these becomes a row. A sibling register that
   cannot be read is still skipped, because the roster is advisory.
3. **A register readable in part is answered in part.** An entry that does not parse, a local edge
   with no target and a malformed reference are each a contradiction with a row, so the docket
   fires. Contradictions and growth are still measured.
4. **What was not measured is unavailable, never zero and never an empty list.** Lint does not check
   force in a register readable only in part, so pending force requests and consolidation candidates
   are then unavailable. They are not derived another way, because force read from a graph with a
   missing edge could be wrong. Citation pressure and the contradictions the alignment lens finds
   stay unavailable until something writes a citation ledger.
5. **A force request needs an authored edge.** A stale force cache that such an edge explains is a
   pending request, counted once. One that no edge explains is a contradiction, because no force
   change was asked for.
6. **The verb computes and does not judge.** It proposes no disposition, prints no text of an
   entry's body and writes nothing.

Rulings 2 and 3 apply rulings 1 to 3 of
`a-reading-verb-reports-a-dangling-local-edge-and-refuses-an-ambiguous-register` to a new verb, so
that entry is not amended, and no threshold changes. `DecisionDocketService` carries the rules, and
`schema/docket-result.schema.json` describes the JSON at schema version 1. The entry format does not
change, so entries stay at `register.spec: 1`.

This is wrong if callers treat an unavailable signal as a quiet one, or if a caller comes to need
the exit code to tell a due docket from a quiet register.

### Consequences

* Good, because every agent gets the same signals and rows from the same register.
* Good, because a gap in what was measured is visible and names its cause.
* Bad, because a script has to read the result, and not the exit code, to learn that a docket is due.
* Bad, because a register with one malformed entry needs a second run after the repair before its
  force requests and candidates are known.
