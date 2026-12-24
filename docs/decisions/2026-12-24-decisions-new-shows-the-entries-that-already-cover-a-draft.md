---
status: accepted
date: 2026-12-24
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-new-shows-the-entries-that-already-cover-a-draft"
  surfaces:
    - "SPEC.md"
    - "README.md"
    - "cli/dart/decisions/lib/src/draft_matches.dart"
    - "cli/dart/decisions/lib/src/new_command.dart"
    - "cli/dart/decisions/lib/src/record.dart"
    - "skills/decide/SKILL.md"
  obsoletes: []
  updates:
    - "decisions-new-owns-the-write-mechanics"
  obsoleted-by: null
  updated-by: []
  bead: "dec-wtw"
  legacy-id: null
---

# decisions new shows the entries in force that already cover a draft, and never refuses on them

## Context and Problem Statement

`decisions new` wrote an entry without showing what the register already held. An agent that skipped
the search, or searched with the wrong words, recorded a decision that an existing entry already
covered or already permitted (memento-engineering/decisions issue 62). The register then held two
rulings on one question, and nothing said so at the moment the second was written.

`decisions-new-owns-the-write-mechanics` leaves to the author whether to record. A program can find
entries that touch the same files or use the same words. It cannot tell whether one of them settles
the question.

## Decision Outcome

**`decisions new` shows the entries in force that already cover a draft before it writes, and never
refuses, asks or changes its exit code because of them.**

1. **The matches inform; judgement stays with the author**, as
   `decisions-new-owns-the-write-mechanics` has it. A mode that refuses until the author answers
   takes a new entry.
2. **An entry written in spite of a match binds like any other.** Withdrawing it is a docket's act,
   as `the-decision-register` has it. Its file is not deleted, for the reasons
   `retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text` gives: citations would dangle and
   the slug could be claimed again.
3. **The comparison covers every register a search from the same place reads**, because an entry in
   another register can govern the same surface. Force is read from the status line, so a grep of
   the register gives the same answer.
4. **The register being written, once it exists, stands for its own name.** A roster's copy of it
   may be staler than the one in a worktree, so the copy is neither compared nor treated as a
   conflict. While the register being written does not exist yet, the copy is all there is to read
   under that name, so it is compared.
5. **A surface match is the same text or a shared existing file**, decided by the one shared
   matcher. Overlap between two globs that share no file is not claimed, because nothing on disk
   shows it.
6. **A title is matched by whole words, and more narrowly than search.** The search rule suits a few
   terms an author chose; a full title under it would list nearly the whole register.
   `lexical-precedent-search` is not amended.
7. **An unreadable register costs the matches, not the write**, and is said on standard error. An
   entry that does not parse is left out and its cause is said, because `new` is now a reader in the
   sense of `an-over-long-slug-is-reported-with-the-limit-that-refused-it`.

This amends ruling 5 of `decisions-new-owns-the-write-mechanics`, on what the verb prints, and leaves
its refusals as they are. `SPEC.md` § Recording holds the exact rules and the list of common words.
Entries stay at `register.spec: 1`.

This is wrong if agents go on recording covered decisions with the matches in front of them, or if
the matches are so many that they go unread.

### Consequences

* Good, because a covered decision is visible at the moment it would be repeated.
* Bad, because the matches print just before the write, so an entry that proves needless is already
  in force and stays so until a docket rules on it.
* Bad, because a similar rule in other words is still missed.
