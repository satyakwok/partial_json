# Contributing

## Before you start

For a bigger change, open an issue first, so we can agree on it. Small
fixes can go straight to a pull request.

## Setup

Use the Blood version pinned in `workspace.blood`.

Run these before you open a pull request:

```sh
blood pkg fetch
blood check
blood test
blood lint
```

All four must pass. `blood lint` must report 0 findings.

## Rules

- A bug fix needs a test that fails without it.
- Keep `caps: []`. No runtime dependencies. No FFI.
- Invalid JSON stays an error. The library does not repair input.
- Commits carry only the names of people.

## Licence

Contributions are under the MIT licence, the same as the project.

## Security

Do not report a security problem in a public issue. See
[SECURITY.md](SECURITY.md).
