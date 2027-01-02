# Changelog

Releases before 0.6.0 have no entry here; see the tags `decisions-v*`.

## Unreleased

Added:

- `decisions docket` computes the four signals of a docket and its rows for one register, as
  readable text or with `--json`. A signal it could not measure is `unavailable`, and it exits 0
  whether or not a docket is due. An unmatched `roster:` surface is no contradiction, as under
  `lint --gate`, and the docket says how many it left out.

Fixed:

- An entry that one entry amends and another replaces, with neither edge cached, can be settled.
  `obsolete` and `vacate` write the target's whole `updated-by`, `update` leaves a pending
  replacement pending, `vacate` refuses an entry a replacement is pending on, and `docket` prints no
  `update` command beside a pending `obsolete`.
- `decisions index` and `decisions search` list an entry whose slug is over the limit, and
  `decisions new` compares a draft with it, where each dropped it before. `index` and `search` count
  such slugs in one `slug.over-limit` diagnostic a register, and `lint` still refuses each. Two
  over-long entries of one slug, or one of an unsupported spec, now make `index`, `search` and
  `docket` refuse the run.

Changed:

- `DecisionMutator.update` returns a `bool`: true when it wrote, false when the retired target's
  `updated-by` already named the successor.
- `decisions clauses` lists pending amendments too, and the `ratify` guide covers them in a
  consolidation without counting them.
- The `ratify` guide computes a docket with `decisions docket --json`, adds the caller's citation
  ledger, and keeps only what needs judgement. The signals, thresholds and rulings of a docket are
  unchanged.

## 0.6.0

Breaking:

- `decisions new` requires `--binds <text>`: what a later change would get wrong without the
  entry. It is written as the first paragraph of the entry. Add it to any script that calls the
  verb. (#103)
- `decisions lint`, with and without `--gate`, fails on a retired entry that still has its text
  (`retired.body-present`). Before you move a CI pin, commit the register and run
  `decisions prune --all`. An entry that was vacated is cut by itself:
  `decisions prune <slug> --successor <slug>`. (#88)
- `decisions obsolete` and `vacate` cut the retired entry to a stub, so its text must be committed
  first. `obsolete` refuses a successor whose clause map misses a clause. (#88, #89)
- `decisions lint` reports a cycle of `obsoletes` edges. (#95)

Added:

- `decisions prune` cuts entries retired earlier, and `decisions clauses` prints the clause map to
  fill in before an entry is restated. (#88, #89)
- `decisions new` shows the entries in force that already cover the draft, and its help lists what
  not to record. (#101, #103)

Fixed:

- `decisions index --surface <repo>/<path>`, the surface filter of `search` and the comparison in
  `decisions new` find an entry through its `roster:` surface. (#105)
- `decisions search` and `index` report a register they cannot fully read, and no longer end in an
  unhandled exception. (#92)
- `lint` names the slug limit when a slug is over it, and the unparsed file when a reference points
  at one. (#93)

Changed:

- The `decide` guide records only lasting rules and explicit rulings, and says what is not a
  decision. (#99, #100, #103)
- The citation graph is generated from a specification proved in Dafny. (#97)
