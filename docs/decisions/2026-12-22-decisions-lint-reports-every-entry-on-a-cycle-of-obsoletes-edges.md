---
status: accepted
date: 2026-12-22
decision-makers:
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-lint-reports-every-entry-on-a-cycle-of-obsoletes-edges"
  surfaces:
    - "cli/dart/decisions/lib/src/graph.dart"
    - "cli/dart/decisions/lib/src/lint.dart"
    - "SPEC.md"
  obsoletes: []
  updates:
    - "decisions-lint-gate-is-the-vended-register-ci-check"
  obsoleted-by: null
  updated-by: []
  bead: "dec-c59"
  legacy-id: null
---

# decisions lint reports every entry on a cycle of obsoletes edges

## Context and Problem Statement

`decisions lint` reported a register clean when its `obsoletes` edges formed a cycle. Two entries
that obsolete each other are both superseded, so neither binds and no successor does. An entry that
obsoletes itself passed too. The force caches of such a register agree with its authored edges,
and that agreement is all lint checked.

The force verbs do not create a cycle, because they refuse a successor that is the target itself or
that is not in force. A hand edit or a merge can. Lint is what a register's CI runs, as
`decisions-lint-gate-is-the-vended-register-ci-check` rules.

## Considered Options

* Report the cycle in lint.
* Refuse to build a graph that holds a cycle.

## Decision Outcome

**Lint reports every entry on a cycle of local `obsoletes` edges, because none of those entries is
in force.**

1. **Every entry on the cycle is reported.** Lint reports by file, and only a person can say which
   edge is the wrong one. An entry that obsoletes itself is a cycle of one.
2. **An entry off the cycle is not reported.** One that a member of the cycle superseded lost its
   force to an ordinary edge. The fault is on the cycle, and it is mended there.
3. **The finding is fatal in plain lint and under the gate.** The gate's one exemption is not
   widened.
4. **The graph still builds, and force is derived as before.** Search and index keep answering from
   a register that holds a cycle, so a person can read it while mending it.
5. **Only `obsoletes` edges inside one register count.** A cycle of `updates` edges takes no entry
   out of force. A cycle through another register is not looked for, because the graph holds one
   register, as `cross-register-force-edges` records.

Refusing to build the graph is rejected because it would stop every verb that reads the register at
the moment someone needs to read it.

This updates `decisions-lint-gate-is-the-vended-register-ci-check`, whose rule set gains one fatal
rule. Under `decisions-prune-refuses-only-on-findings-of-the-entries-it-cuts`, a prune now refuses
to cut an entry on a cycle that still has its text, and that is wanted: the text may be the rule
that should bind. The rule is `edge.obsoletes-cycle`, and `SPEC.md` states it under Linting. The
entry format does not change, so entries stay at `register.spec: 1`.

This is wrong if two entries can come to replace each other on purpose, or if force stops being
derived from incoming `obsoletes` edges.

### Consequences

* Good, because a merge that leaves a surface with no rule in force fails CI instead of passing it.
* Good, because each file that may need the edit is named.
* Bad, because a register that already holds a cycle fails lint on upgrade.
* Bad, because no verb mends a cycle. A person removes the wrong edge by hand and restores the
  text of the entry that should bind from git.
* Bad, because a cycle that passes through another register is still not reported.
