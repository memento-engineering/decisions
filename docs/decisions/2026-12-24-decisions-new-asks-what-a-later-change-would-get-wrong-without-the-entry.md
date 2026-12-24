---
status: accepted
date: 2026-12-24
decision-makers:
  - "Nico Spencer"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-new-asks-what-a-later-change-would-get-wrong-without-the-entry"
  surfaces:
    - "SPEC.md"
    - "templates/decision.md"
    - "cli/dart/decisions/lib/src/new_command.dart"
    - "cli/dart/decisions/lib/src/record.dart"
    - "skills/decide/SKILL.md"
  obsoletes: []
  updates:
    - "decisions-new-owns-the-write-mechanics"
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# decisions new asks what a later change would get wrong without the entry

Without this entry: A later change makes the answer optional or has the verb judge it, and entries that bind nobody fill the register again.

## Context and Problem Statement

Agents recorded too much. In one adopter's register the entries went from 3 to 31 in four days, and
by the reporter's reading about three of the last twelve were rules later work must follow
(memento-engineering/decisions issue 59). The others described behaviour the code and its tests
already hold. The `decide` guide held the test for a warranted entry, but the verb that writes the
entry did not ask it.

`decisions-new-owns-the-write-mechanics` lists the verb's required inputs and leaves judgement to
the author. On 2026-12-23 Nico Spencer ruled that the guide names these wrong records and that the
verb asks the question.

## Decision Outcome

**An author cannot record through `decisions new` without saying what a later change would get wrong
without the entry.**

1. **The answer is a required input, and a blank one is no answer.** This amends ruling 2 of
   `decisions-new-owns-the-write-mechanics`; the rest of that entry stands.
2. **The program checks that an answer exists, never whether it is good.** Judgement stays with the
   author and the reviewer.
3. **The answer is part of the entry's text**, so a reviewer meets it in the diff. It is neither
   front matter nor a lint rule, so `madr-profile` is unchanged and an entry written by hand without
   it stays valid. Entries stay at `register.spec: 1`.
4. **Instructions for working a tool, and descriptions of what code does today, are not recorded.**
   The first belong in the tool, and the second bind nobody. A person's explicit request for a
   record still overrides the exclusions.

The `decide` guide holds the list of what not to record, and `SPEC.md` § Recording the exact form of
the answer.

This is wrong if entries that bind nobody keep arriving with an answer filled in, or if authors write
entries by hand to avoid the question.

### Consequences

* Good, because a reviewer can reject a weak reason at a glance.
* Bad, because an author can still write an empty phrase and the verb accepts it.
* Bad, because every script that calls the verb has to pass the new input.
