---
status: accepted
date: 2027-01-01
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "an-entry-leaves-force-with-nothing-owed-on-it"
  surfaces:
    - "SPEC.md"
    - "cli/dart/decisions/lib/src/mutation.dart"
    - "cli/dart/decisions/lib/src/docket.dart"
  obsoletes: []
  updates:
    - "force-mutations-scope-cleanliness-to-touched-entries"
    - "successor-updated-by-dirt-does-not-block-force-mutation"
  obsoleted-by: null
  updated-by: []
  bead: "dec-30e"
  legacy-id: null
---

# An entry leaves force with nothing owed on it

Without this entry: A later change narrows what a retirement writes, or lets one pending edge block another again, and an entry that was both amended and replaced can then be settled by no verb.

## Context and Problem Statement

Each force verb wrote its own half of one entry's cache and then refused because the other half was
stale. An entry that one later entry amended and another replaced, with neither edge cached, could
therefore be settled by no verb. It stayed `accepted` although it had been replaced, and only a hand
edit, which the format forbids, got it out. `decisions vacate` refused an entry with a pending
amendment for the same reason. A review reproduced both on 2027-01-01.

`force-mutations-scope-cleanliness-to-touched-entries` has a verb refuse on any finding of its
target. `successor-updated-by-dirt-does-not-block-force-mutation` exempts a cache that a later
operation will derive, and does so for the successor alone.

## Decision Outcome

**An entry leaves force with nothing owed on it, and no pending edge blocks the write that settles
another.**

1. **The verb that retires an entry settles its amendments too.** No verb amends an entry out of
   force, so an amendment left pending at retirement could never be settled.
2. **An entry with a replacement is superseded and never withdrawn.** While any entry authors a
   replacement of it, a withdrawal is refused, whichever successor is offered, and the refusal says
   who replaces it.
3. **An amendment does not wait for a replacement.** Recording one leaves the pending replacement
   for the operation that settles it. Every other finding on the target still refuses.
4. **A retirement never overwrites a cached name that no authored edge explains.** The name may be
   the only trace of a lost edge, so the retirement is refused.
5. **A retirement accounts for the amendments it settles.** Where a successor owes an account of
   clauses, a pending amendment is in it like any other.
6. **A docket asks for the replacement alone.** While a replacement in force is pending, the
   amendments of the same entry are still counted as pending requests, and no operation of their own
   is asked for.
7. **Repeating an amendment that a retirement settled is no failure.** It changes nothing and says
   so, even when the amendment has since been replaced. Any other amendment of a retired entry is
   refused.

Settling several targets in one operation stays rejected, for the reason
`successor-updated-by-dirt-does-not-block-force-mutation` gives. Letting a withdrawal settle a
replaced entry is rejected because the entry would then not name what replaced it.

This updates both entries named above: the first, because a retirement now writes the whole cache of
its target, and the second, because a pending replacement on the target is now exempt for an
amendment. A verb still writes its target alone, and lint does not change. Ruling 5 keeps ruling 2 of
`decisions-obsolete-refuses-a-clause-map-that-misses-a-clause`, which would otherwise miss an
amendment nobody had cached. `SPEC.md` states the writes under What a force verb writes, and
`mutation.dart` and `docket.dart` carry them. Entries stay at `register.spec: 1`.

This is wrong if an entry is found out of force with an amendment owed that was recorded before it
was retired, or if a retirement hides an amendment that somebody still had to rule on.

### Consequences

* Good, because the verbs settle such an entry in either order, and every command a docket prints for
  it runs.
* Good, because a stale name with no edge behind it still stops the write.
* Bad, because a retirement records amendments that no docket ruled on one by one.
* Bad, because a docket can count more pending requests than it lists operations.
