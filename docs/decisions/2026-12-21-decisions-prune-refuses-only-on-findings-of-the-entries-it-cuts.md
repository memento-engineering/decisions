---
status: accepted
date: 2026-12-21
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-prune-refuses-only-on-findings-of-the-entries-it-cuts"
  surfaces:
    - "cli/dart/decisions/lib/src/mutation.dart"
    - "SPEC.md"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: "dec-yww"
  legacy-id: null
---

# decisions prune refuses only on findings of the entries it cuts

## Context and Problem Statement

`decisions prune` cuts entries that were retired before retirement cut the text itself. It writes
through the same candidate lint as the force verbs, and
`force-mutations-scope-cleanliness-to-touched-entries` has those refuse on findings of the target or
its successor. A force verb always has a successor in force, because it requires one. A prune does
not: the entry that superseded its target may since have been superseded too, and may still hold its
own text.

On such a chain the force verbs' scope would refuse the older entry because the newer one is not cut
yet. The same scope would keep withdrawn text in the tree because a successor has an unrelated
surface that matches nothing. Neither finding says anything about the text being cut.

`retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text` rules that the backlog is cut and that
only committed text is cut. It leaves open which findings stop a cut.

## Considered Options

* Refuse on findings of the entries being cut, and of no other.
* Reuse the force verbs' scope: the entry and its successor.

## Decision Outcome

**A prune refuses on a finding of an entry it cuts, and on a finding of no other entry.**

1. **The successor is another entry.** A finding on an entry being cut refuses the write. A finding
   on any other entry, the successor included, does not, and standalone lint goes on reporting it.
2. **A register that cannot be read is refused whole.** When an entry does not parse, or the local
   edges do not form a graph, no cached force can be trusted, so nothing is cut. This is a failure
   to read, not a finding on another entry.
3. **Cutting everything is all or nothing.** When all retired entries are cut together, one refusal
   stops every cut, and the refusal names each entry that has to be settled first.

Reusing the force verbs' scope is rejected because a chain of retired entries could then be cut only
from its newest end, and any drift on a successor would hold back text that is already withdrawn.
Pruning changes no force, so the successor's state is not an input to it: the stub takes only the
successor's name.

The force verbs keep their own scope, so `force-mutations-scope-cleanliness-to-touched-entries` and
`successor-updated-by-dirt-does-not-block-force-mutation` are unchanged. `SPEC.md` states this scope
under Pruning, and `DecisionPruneService` carries it.

This is wrong if a stub comes to depend on what its successor says rather than on its name. The
successor's findings would then bear on the cut.

### Consequences

* Good, because a chain of retired entries can be cut in any order, and all at once.
* Good, because drift elsewhere in a register does not keep withdrawn text in the tree.
* Bad, because a cut can point at a successor that lint still reports, or that is itself retired, so
  a reader may follow two stubs to reach the rule in force.
