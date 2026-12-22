---
status: accepted
date: 2026-12-22
decision-makers:
  - "Nico Spencer"
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "a-docket-proposes-one-entry-to-restate-an-entry-with-five-amendments"
  surfaces:
    - "SPEC.md"
    - "skills/ratify/SKILL.md"
  obsoletes: []
  updates:
    - "docket-triggers"
    - "retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text"
  obsoleted-by: null
  updated-by: []
  bead: "dec-bhn"
  legacy-id: null
---

# A docket proposes one entry to restate an entry with five amendments, and the row fires no docket

## Context and Problem Statement

An entry in force that later entries amend keeps its own text, stale clauses included. A reader
has to open the entry and every amendment to know the rule, and a grep can land on a clause that
no longer binds. On 2026-12-22, 13 of the 359 entries in force across seven registers had five or
more amendments in force, and the most amended had ten. For the twelve of them in the `grid`
register, an entry and its amendments together ran to about 9,500 words at the median.

`retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text` cuts only what is out of force and
left an amended entry in force out of scope.
`decisions-obsolete-refuses-a-clause-map-that-misses-a-clause` made a restatement account for every
clause. Neither says when a restatement is due or who proposes it, and `docket-triggers` gives a
docket rows only for its four signals.

## Decision Outcome

**Every docket that fires also lists each entry of its register that has five or more amendments in
force, and proposes one new entry that restates the current rule and retires what it absorbs.**
(Nico Spencer's ruling, 2026-12-22.)

1. **It is a row and not a signal.** The four signals alone fire a docket. An amended entry waits
   for the next docket that fires for another reason, and no docket is held for it alone.
2. **An amendment that does other work stays in force.** One that also amends another entry in
   force, or that an entry outside the group amends, is not retired. The new entry restates what it
   says about the original and amends it. Every other amendment is retired with the original.
3. **One agent drafts and another checks the meaning.** The second agent reads the originals and
   the draft without the drafter's reasoning. A tool can show that every clause is accounted for,
   and only a reader can show that it still means the same.
4. **The owner rules before anything is retired.** Until then the draft stays outside the register,
   so it binds nobody.
5. **Rulings stay in the register that fired.** An amendment held in another register counts toward
   the five, because a reader has to open it too. One the roster cannot resolve is not counted,
   because its force cannot be read, and while the original has one its row waits without a draft.
   This docket never retires an amendment of another register, and that register's own docket rules
   on the new entry's edge to it.
6. **What the original amended stays amended.** The new entry takes over the original's amendments
   of entries still in force, unless every clause that made one is dropped. Otherwise retiring the
   original would end them unseen.
7. **Consolidations are applied last.** A docket's other rulings can change the group a draft was
   written over. A draft that no longer covers its group waits for the next docket.

Items 5 to 7 were settled when the work was refined and are not Nico Spencer's words.

This updates `docket-triggers`, which gains a class of row and no signal, and whose scope of one
register is kept. It updates `retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text`, which
now has a route for an amended entry in force; its rule that such an entry keeps all of its text
until it is retired stands. `skills/ratify/SKILL.md` carries the practice, and `SPEC.md` names the
row under The docket. The front matter is unchanged, so entries stay at `register.spec: 1`.

This is wrong if owners keep rejecting or deferring these rows, or if a rule that still binds is
found lost after a consolidation that passed both the second reading and the owner.

### Consequences

* Good, because a much amended rule comes back to one entry that a reader can follow alone.
* Good, because the reading is paid once, by two agents, and not by every later reader.
* Bad, because a docket that lists a candidate costs a full reading of its group, twice.
* Bad, because a register whose signals stay quiet keeps its stale clauses until one fires.
* Bad, because a shared amendment is still read beside the new entry.
