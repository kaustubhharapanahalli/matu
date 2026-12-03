# Contributing to Matu

Thank you for helping. Three things to know before you start.

## 1. Sign the contributor agreement

Every contribution needs the [Contributor Licence Agreement](CLA.md). You keep
your copyright. The agreement lets the project change its licence or also be
offered under other terms, such as a paid app, while promising that your code
stays available under an open-source licence. To agree, add the sentence in
[section 8 of the agreement](CLA.md#8-how-to-agree) to your first pull
request. A pull request without it cannot be merged.

## 2. Open an issue first

For anything larger than a typo, open an issue describing the change before
writing code, so the work is not duplicated or turned down after the fact.

## 3. Work test-first

Read [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) before changing code. In
short:

- Each behaviour gets a failing test before its code.
- Each functional block has unit tests, a functional test and a determinism
  test, and every guard has its own test.
- The checks must pass. After cloning, run `uvx pre-commit install` so they
  run before each commit; CI runs them again on every pull request.
- Commit messages say what changed and why.

## Name and logo

Forks are welcome, but distributed forks need their own name and icon; see
[TRADEMARKS.md](TRADEMARKS.md).
