---
status: accepted
date: 2026-12-21
decision-makers:
  - "nico"
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text"
  surfaces:
    - "SPEC.md"
    - "cli/dart/decisions/lib/src/mutation.dart"
    - "cli/dart/decisions/lib/src/lint.dart"
    - "templates/**"
  obsoletes: []
  updates:
    - "madr-profile"
    - "force-mutations-scope-cleanliness-to-touched-entries"
    - "decisions-lint-gate-is-the-vended-register-ci-check"
  obsoleted-by: null
  updated-by:
    - a-docket-proposes-one-entry-to-restate-an-entry-with-five-amendments
    - decisions-obsolete-refuses-a-clause-map-that-misses-a-clause
  bead: "dec-r99"
  legacy-id: null
---

# Retiring an entry cuts it to a stub, and git keeps its text

## Context and Problem Statement

A retired entry kept its title and body, with only its front matter saying it no longer binds. A
title states a rule, so a grep that matches a retired title or clause prints an instruction with
no sign that it was withdrawn. An agent that goes through `decisions search` sees the status; an
agent that greps may not. No failure of this kind has been observed. The exposure is what is
being closed.

On 2026-12-21, 12 of 681 entries across eleven org registers were superseded. In a scratch copy
of the `grid` register, cutting its five superseded entries to stubs added no lint finding, and
deleting them added eleven `edge.dangling-local` findings.

`SPEC.md` calls the body immutable, which `spec-and-artifact-versioning` credits to
`madr-profile`. That rule protects what a binding decision says. It was not written to keep
withdrawn text in the working tree.

## Considered Options

* Delete the file.
* Move the file to a directory of retired entries.
* Cut the entry to a stub, as a separate step after retirement.
* Cut the entry to a stub in the write that retires it.

## Decision Outcome

**Retiring an entry cuts it to a stub in the same write: the file, slug and front matter stay, and
the title and body are replaced by a pointer to the successor.** (nico's ruling, 2026-12-21.)

1. **The body is immutable while the entry is in force.** An entry superseded, vacated or rejected
   keeps no authored text. An entry that another only updates is in force and keeps all of its
   text.
2. **The stub has one form.** Its H1 is `Retired:` and the force, and its body says the entry is
   not in force, names the successor where there is one, and gives the `git log -p` command that
   shows the original. `templates/` carries the form, so a register with no tooling writes it by
   hand.
3. **`decisions obsolete` and `decisions vacate` write the stub with the force cache.** The docket
   has already ruled on the retirement, so pruning asks for no second ruling. `vacate` records no
   successor in the front matter, so the stub is where a vacated entry names it.
4. **`decisions prune` cuts entries retired before this rule.** It takes one slug or `--all`, and
   refuses an entry in force.
5. **No text is cut that git does not hold.** All three verbs refuse, writing nothing, when the
   target's body is not committed at `HEAD` as it stands in the working tree.
6. **Lint enforces it.** `retired.body-present` reports a retired entry whose body is not the
   stub, in plain lint and under `--gate`.

Deletion is rejected because citations would dangle and the slug could be claimed again. A
directory of retired entries is rejected because its text still answers a grep. A separate step
alone is rejected because the stale text stays until someone runs it.

This updates `madr-profile`, whose body rule now ends with force;
`force-mutations-scope-cleanliness-to-touched-entries`, whose verbs wrote only the target's cache;
and `decisions-lint-gate-is-the-vended-register-ci-check`, whose rule set gains one fatal rule
with its single exemption unwidened. The front matter is unchanged, so entries stay at
`register.spec: 1`.

An entry in force with an amended clause is out of scope: its text is stale only in part, and
cutting it would remove rules that bind.

### Consequences

* Good, because a grep of the working tree no longer returns the title or text of a retired rule.
* Good, because every citation of a retired entry still lands on a file that names what to read.
* Bad, because the slug stays, and a slug often states the withdrawn rule in short.
* Bad, because a register with retired entries fails lint on upgrade until it runs
  `decisions prune`.
* Bad, because a shallow clone cannot show the original, nor can a squashed branch that both
  wrote and retired an entry. The successor has to say what it replaced and why.
