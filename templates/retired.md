# Retired entry stub

Use one of these when an entry goes out of force and no `decisions` binary is there to write it.
Commit the entry first, so that git holds its text. Then keep the front matter, with its new
`status` and back-edge, and replace everything below it with the form for that status. Add nothing
to the form: `decisions lint` reports a retired entry that holds any other text.

`{successor}` is a slug, or `<repo>#<slug>` for an entry in another register. `{path}` is the
entry's path from the repository root.

`status: superseded by {successor}`:

```markdown
# Retired: superseded by {successor}

Not in force. Read {successor} instead.
Original text: `git log -p -- {path}`
```

`status: deprecated`, which is a vacated entry:

```markdown
# Retired: vacated

Not in force. Read {successor} instead.
Original text: `git log -p -- {path}`
```

`status: rejected`:

```markdown
# Retired: rejected

Not in force. It has no successor.
Original text: `git log -p -- {path}`
```
