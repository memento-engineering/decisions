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
  slug: "an-over-long-slug-is-reported-with-the-limit-that-refused-it"
  surfaces:
    - "cli/dart/decisions/lib/src/entry.dart"
    - "cli/dart/decisions/lib/src/lint.dart"
    - "cli/dart/decisions/lib/src/register_union.dart"
  obsoletes: []
  updates:
    - "a-registers-slug-limit-is-a-caller-setting-80-by-default"
  obsoleted-by: null
  updated-by:
    - index-and-search-never-leave-an-entry-out-for-the-length-of-its-slug
  bead: "dec-s4s"
  legacy-id: null
---

# An over-long slug is reported with the limit that refused it, and an edge to it with the file that did not parse

## Context and Problem Statement

On 2026-12-22 an agent read the grid's register without the slug limit that register needs. Every
entry over the default limit was reported with the words a misspelt slug gets, and every entry
pointing at one was reported as citing something absent. The agent concluded that the register was
broken. Nothing it was shown mentioned a length or a limit.

`a-registers-slug-limit-is-a-caller-setting-80-by-default` caused the first half: its ruling 4 has a
reader report an over-long slug "with the same diagnostic as before", while recording a slug over
the limit already names the limit. The second half follows from the first, because an entry that
does not parse is dropped, and an edge to it then has no target. On 2026-12-22 nico asked for lint
to say what happened.

## Considered Options

* Say the cause in the two findings that already exist.
* Add a rule for a register read under too low a limit.
* Suggest a shorter slug.

## Decision Outcome

**A reader that refuses a slug for its length says so and names the limit that applied, and an edge
whose target is in the register but does not parse is reported with the file that holds the
target.**

1. **The cause is part of the finding.** An entry over the limit is still malformed and still
   dropped. Its report now gives the slug's length, the limit that refused it, and the setting that
   reads a register with longer slugs. A slug that is not kebab-case is a different fault and is
   reported without a length or a limit, whatever its length.
2. **An edge to an unparsed entry is told apart from an edge to nothing.** The edge is still
   dangling, because an entry that did not parse cannot be resolved. The report names the file, so
   the reader mends one file or one setting instead of the entry that cites it.
3. **The file is found by its name alone.** An entry's file name carries its slug, so nothing is
   read out of an entry that did not parse. A legacy id is in no file name and is not looked for.
4. **Every reader says the same words.** Lint, search and index report both faults through one
   shared wording, so a reader who moves between them recognises the fault.

A new rule is rejected because both faults already fail lint and the CI gate; what was missing is
the cause. Suggesting a shorter slug is rejected because a slug already cited cannot be renamed
freely.

This updates `a-registers-slug-limit-is-a-caller-setting-80-by-default`, ruling 4: "with the same
diagnostic as before" now reads "with a diagnostic that names the limit that applied". The rest of
that entry stands: the limit stays with the caller, and no file in the register states it. The
rule ids, exit codes and exemption that `decisions-lint-gate-is-the-vended-register-ci-check` fixes
do not change, and neither does which edges
`a-reading-verb-reports-a-dangling-local-edge-and-refuses-an-ambiguous-register` reports. The
wording lives in `parseEntry` and `DecisionLintDiagnostic`. Entries stay at `register.spec: 1`.

This is wrong if a caller comes to depend on the wording of a finding instead of its rule id, or if
a file's name stops carrying its entry's slug.

### Consequences

* Good, because every entry refused for its length names the setting to change.
* Good, because one unparsed entry no longer reads as a fault in each entry that cites it.
* Bad, because a script that matched the old wording of either finding must match the new one or,
  better, the rule id.
* Bad, because a composed caller is told of the command-line option, while the lasting fix is the
  limit its station supplies.
