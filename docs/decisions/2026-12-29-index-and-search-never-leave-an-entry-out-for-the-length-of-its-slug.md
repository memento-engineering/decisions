---
status: accepted
date: 2026-12-29
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "index-and-search-never-leave-an-entry-out-for-the-length-of-its-slug"
  surfaces:
    - "SPEC.md"
    - "cli/dart/decisions/lib/src/entry.dart"
    - "cli/dart/decisions/lib/src/register_union.dart"
    - "cli/dart/decisions/lib/src/index_command.dart"
    - "cli/dart/decisions/lib/src/search_command.dart"
    - "cli/dart/decisions/lib/src/draft_matches.dart"
    - "cli/dart/decisions/lib/src/docket.dart"
  obsoletes: []
  updates:
    - "an-over-long-slug-is-reported-with-the-limit-that-refused-it"
    - "a-registers-slug-limit-is-a-caller-setting-80-by-default"
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# decisions index and search never leave an entry out for the length of its slug

Without this entry: A later change makes index or search drop an over-long entry again, or lets another verb skip the limit, and a short list reads as complete.

## Context and Problem Statement

`decisions index` and `decisions search` are how an agent finds the entries that govern a file. Both
dropped every entry whose slug was over the slug limit, printed what was left and exited `0`. On
2026-12-28, over a register of long slugs, `index --surface` listed 12 entries for one file; with
the limit raised it listed 17. The short list read as complete.

`a-registers-slug-limit-is-a-caller-setting-80-by-default` has every read apply the limit, and
`an-over-long-slug-is-reported-with-the-limit-that-refused-it` has an entry over it dropped. The
limit is a rule for writing a slug. A reader can read a longer one without harm.

## Considered Options

* Read the entries, and say how many slugs are over the limit.
* Exit non-zero when an entry is dropped for its slug.
* State the limit in the register.

## Decision Outcome

**`decisions index`, `decisions search`, the comparison `decisions new` prints and the register union
`decisions docket` reads never leave an entry out for the length of its slug.**

1. **Length alone hides nothing from these four reads.** An entry over the limit is listed, found and
   compared like any other, and an edge to it resolves. An entry that is malformed in another way is
   still left out and reported.
2. **The caller of index or search is told once a register.** The report counts the slugs over the
   limit, because lint still refuses them. It is not repeated for each entry, because the list is
   what the caller asked for. It has a rule of its own, because a malformed entry is one that was
   left out.
3. **Every other read keeps the limit.** Lint, doctor, the advisory roster and the verbs that write
   hold it as before; for `decisions new` that is the slug it records. `decisions clauses` and
   `decisions render` still refuse a register with an over-long slug. A refusal is said aloud, so it
   never passes for a complete answer.
4. **An entry that is read is held to every rule of the read.** Two over-long entries that claim one
   slug, or one of an unsupported spec, stop the run, as
   `a-reading-verb-reports-a-dangling-local-edge-and-refuses-an-ambiguous-register` rules for any
   entry. For `decisions new` this costs the comparison and not the write.

A non-zero exit is rejected because it costs every caller a second run with an option it has to know.
A limit stated in the register is rejected because ruling 2 of the slug-limit entry refuses it.

This updates `an-over-long-slug-is-reported-with-the-limit-that-refused-it`: rulings 1 and 4, that an
over-long entry is dropped and that every reader reports it in the same words, no longer hold for
these four reads. It updates `a-registers-slug-limit-is-a-caller-setting-80-by-default`: rulings 3
and 4, that every read applies the limit and reports a longer slug as malformed, no longer hold for
them either. Two clauses of its falsifier fall with that: the one on a reader that must accept longer
slugs, and the one on a run that reads and writes one register under two limits, since
`decisions new` compares past the limit and records under it. The rest of both entries stands, and no
file in the register states the limit.

`DecisionRegisterUnion` carries the rule, and `SPEC.md` § Location and identity states it. No file's
meaning changes, so entries stay at `register.spec: 1`.

This is wrong if a caller comes to need one of these reads to leave an over-long entry out, or if
over-long slugs pile up because the count goes unread.

### Consequences

* Good, because an agent that does not know a register's limit still finds every entry that governs
  a file.
* Good, because one line replaces a diagnostic for each over-long entry and each edge to one.
* Bad, because a register these reads answered in part is now refused when an over-long entry hides
  a duplicate slug or an unsupported spec.
* Bad, because the count names no entry; lint does.
