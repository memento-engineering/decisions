---
status: accepted
date: 2026-12-22
decision-makers:
  - "Nico Spencer"
  - "governor"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-obsolete-refuses-a-clause-map-that-misses-a-clause"
  surfaces:
    - "SPEC.md"
    - "cli/dart/decisions/lib/src/clause_map.dart"
    - "cli/dart/decisions/lib/src/mutation.dart"
  obsoletes: []
  updates:
    - "retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text"
  obsoleted-by: null
  updated-by: []
  bead: "dec-e5g"
  legacy-id: null
---

# decisions obsolete refuses a clause map that misses a clause

## Context and Problem Statement

One new entry can restate an entry in force together with the amendments it has gathered, and then
retire them. Retirement cuts the old text in the same write, so a clause lost in the restatement can
no longer be found in the working tree. Nothing showed whether a restatement had dropped a rule that
still binds.

`retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text` left entries in force with an amended
clause out of scope. On 2026-12-22 Nico Spencer ruled that a tool refuses a map that misses a
clause.

## Decision Outcome

**An entry that restates others with a clause map says what became of each of their clauses, and the
verb that retires them refuses while any clause is unaccounted for.** (Nico Spencer's ruling,
2026-12-22.)

1. **The map is part of the restating entry.** The account then stays readable after the old text is
   gone. Each clause is carried, dropped with a reason, or left binding in an amendment that is not
   retired.
2. **The account covers the entry being retired and every amendment of it still in force.** An
   amendment that cannot be read is a refusal, because an account with an unread part would pass for
   a complete one.
3. **The check is made at retirement and not by lint.** Lint runs on a tree where the retired text is
   already gone (the governor's call).
4. **One account serves several retirements, in either order.** A row about an entry outside the
   current retirement is therefore not an error.
5. **The account is finished before the entry is recorded.** It is body text, so the rule that a body
   is immutable while its entry is in force holds for it, and a refusal is no licence to edit it. An
   amendment that lands later is retired by an entry of its own, which also amends the restating
   entry.
6. **Completeness is checked and meaning is not.** Whether a clause was restated faithfully is for a
   second reader and the owner.
7. **An ordinary replacement owes no map.** It is retired as before.

`SPEC.md` states the format under The clause map, and `clause_map.dart` carries it. The front matter
is unchanged, so entries stay at `register.spec: 1`. `cross-register-force-edges` stands: an
amendment in an absent register is still not a lint finding, and only a retirement that has to read
it stops.

This is wrong if clauses that were each accounted for are still found lost after a retirement, or if
retired text comes to stay readable in the working tree.

### Consequences

* Good, because a dropped rule is a written choice with a reason.
* Good, because an author starts from a printed list of the clauses to account for.
* Bad, because an entry whose outcome is prose is one clause, so the map cannot show a rule lost
  inside it.
* Bad, because a restating entry carries a table that grows with what it absorbs.
* Bad, because a committed map that is wrong about a clause of the retired entry has no repair by a
  verb, so the retirement waits for the owner's ruling at a docket.
