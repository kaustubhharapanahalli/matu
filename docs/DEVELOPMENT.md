---
type: Design Document
title: Matu — development process
description: How Matu is built — the workflow and its gates, test-first per functional block, the test tiers, and the definition of done.
resource: docs/DEVELOPMENT.md
tags: [matu, process, tdd, testing, macos]
timestamp: 2026-12-03T23:30:00Z
status: accepted
version: v4
---

# Development process

This is the one page to read before changing code. It says what order work happens
in, what must exist before a piece is called done, and why each rule is there.

## 1. Stages and gates

Work moves through four stages. Each ends in a gate; nothing moves past a gate
that has not been passed.

| Stage                | Output                                                    | Gate                                                   |
| -------------------- | --------------------------------------------------------- | ------------------------------------------------------ |
| Describe             | A GitHub issue listing the behaviours, guards and tests   | The behaviours and guards are agreed on the issue      |
| Build a block (TDD)  | Unit tests, then code, then a functional test             | `scripts/check.sh` green; definition of done met       |
| Integrate in the app | The block wired into the SwiftUI app                      | Checked by hand on a built `.app`                      |
| Release              | A tagged version, a `CHANGELOG.md` entry, a signed `.app` | Live adapter tests pass and the app is checked by hand |

**Why gates:** a menu-bar app touches microphone, screen-audio and calendar
permissions. Mistakes there are invisible in unit tests and only show on a real
Mac, so each layer is closed before the next one is built on it.

## 2. Architecture rule: pure core, thin edges

Code lives in three layers, and tests depend on the split.

- **`MatuCore`** — pure Swift: models, transcript merge, notes alignment,
  chunking, prompts, summary parsing, storage format, search. No AVFoundation,
  ScreenCaptureKit, Speech, EventKit or networking types appear in its public API.
  Everything here is unit-testable in milliseconds.
- **Adapters** — one per operating-system boundary, each behind a protocol
  defined in `MatuCore`:

  | Protocol (port)      | Real adapter                           | Test double              |
  | -------------------- | -------------------------------------- | ------------------------ |
  | `AudioCapturing`     | AVAudioEngine mic + SCStream audio     | writes fixture files     |
  | `SpeechTranscribing` | `SpeechAnalyzer` / `SpeechTranscriber` | returns fixture segments |
  | `ChatModel`          | OpenAI-compatible HTTP client          | scripted responses       |
  | `CalendarSource`     | EventKit                               | fixed events             |
  | `Clock`, `IDSource`  | system time, UUID                      | fixed values             |

- **`Matu` (app)** — SwiftUI views and wiring only. No logic that a test would
  want to reach; if a view needs a decision made, the decision moves into
  `MatuCore`.

**Why:** without full Xcode there is no UI-test runner, so anything left in the
app layer is only checked by hand. Keeping the app thin keeps the hand-checked
surface small.

## 3. Functional blocks

A functional block is the unit of work and of testing: one named piece of
behaviour you could point to in the app. Work is tracked as GitHub issues on
this repository; an issue for a block lists its behaviours, its guards and the
test that covers each. The table below lists the blocks.

| Block                     | Layer   | What it does                                                                                |
| ------------------------- | ------- | ------------------------------------------------------------------------------------------- |
| Models and `meeting.json` | core    | Meeting metadata, status, IDs, on-disk encoding                                             |
| Transcript merge          | core    | Interleave Me / Others segments by time; drop mic echo duplicates                           |
| Notes alignment           | core    | Attach each typed note line and Mark to its time in the transcript                          |
| Chunking                  | core    | Split long transcripts to fit the model's context, with overlap                             |
| Prompt builder            | core    | Template + notes + transcript chunk → chat messages                                         |
| Chat model client         | adapter | `/v1/models`, `/v1/chat/completions`, `<think>` stripping, errors                           |
| Model loader              | adapter | Load the model with the planned context, unload it after                                    |
| Summary parser / renderer | core    | Model output → validated sections → `summary.md`                                            |
| Meeting store             | core    | Folder layout, atomic writes, listing, retention                                            |
| Pipeline                  | core    | Status transitions: recording → transcribing → (waiting to summarise) → summarising → ready |
| Search                    | core    | Search across all meetings' transcripts, notes and summaries                                |
| Calendar matching         | core    | Pick the event for a recording; title, attendees, template                                  |
| Audio capture             | adapter | Mic and call audio to separate files, levels, pause                                         |
| Transcriber               | adapter | On-device speech per track, with timestamps                                                 |
| MCP server                | adapter | Read-only access to meetings for AI tools                                                   |
| App screens               | app     | Recorder/notepad, library, transcript, settings                                             |

Build order follows the pipeline: core blocks first (they need nothing else),
then adapters, then the app. The first end-to-end milestone is **import an audio
file → transcript → summary in the library**, which exercises everything except
live capture.

## 4. Test-driven development, per block

The loop for each behaviour of a block:

1. **Red.** Write one test for one behaviour. Run it. Confirm it fails, and fails
   for the reason you expect (an assertion, not a compile error in an unrelated
   file). A test that passes before the code exists tests nothing.
2. **Green.** Write the smallest code that makes it pass.
3. **Refactor.** Clean up with the tests green. Run the suite again.
4. Commit. Next behaviour.

One test at a time, never all the tests then all the code: writing tests in bulk
up front means they test the design you imagined, not the one the code needed.

### What every block must test

- **Unit tests** — the block on its own: boundaries (empty input, one item,
  overlap at exactly the same timestamp), invariants, encoding round-trips.
- **A functional test** — the block inside the pipeline on a tiny fixture,
  producing a real file or value. A block with only unit tests can pass while the
  pipeline using it is broken.
- **A determinism test** — the same input, run twice, gives byte-identical
  output. Time, IDs and randomness are injected (`Clock`, `IDSource`), never read
  directly inside a core function.
- **One test per guard** — see below. A guard without a test is a comment.

### Guards: fail loudly, never fall back silently

The failure this app must not have is one that exits normally with plausible but
wrong output. Each of these is a guard with its own test:

| Situation                                     | Required behaviour                                                                      |
| --------------------------------------------- | --------------------------------------------------------------------------------------- |
| Model server unreachable                      | Transcript is saved; status `failed` with the reason; "Summarise again" works           |
| Summary schedule says not now                 | Transcript is saved; status waiting to summarise with the reason; "Summarise now" works |
| Chosen model not in the server's `/v1/models` | Error naming the model; never silently use another model                                |
| Screen-audio permission missing in call mode  | Refuse to start, or warn and record; never silently record mic only as a call           |
| Speech model not installed for the language   | Error offering the download; never fall back to another language                        |
| Audio with no speech                          | "No speech found"; no empty or invented summary                                         |
| Model output missing required sections        | Retry once, then fail with the raw output kept; never save a partial summary            |
| Disk write fails while recording              | Stop with an error; never keep "recording" with nothing being written                   |
| Context window overflow                       | Chunk; never truncate the transcript silently                                           |

## 5. Test tiers

| Tier          | Runs                           | Needs                          | Command                            |
| ------------- | ------------------------------ | ------------------------------ | ---------------------------------- |
| Unit          | Every commit and in CI         | Nothing                        | `scripts/check.sh`                 |
| Functional    | Every commit and in CI         | Fixtures in `Tests/…/Fixtures` | `scripts/check.sh`                 |
| Live adapters | Before integration and release | Mic, speech model, LLM server  | `MATU_LIVE=1 scripts/check.sh`     |
| Manual app    | Before merge of app changes    | A built `.app`                 | by hand: record, import, summarise |

- Tests use **Swift Testing** (`import Testing`), which ships with the Command
  Line Tools; no Xcode is needed.
- Live tests are **opt-in, not skipped**: without `MATU_LIVE=1` they are
  disabled with a stated reason that shows in the test output. Speech fixtures
  are made with macOS `say` when the tests run and are never committed: Apple's
  licence does not allow the system voices' output to be redistributed.
- LLM output is never asserted word for word. Live LLM tests assert structure
  (sections present, timestamps valid and inside the meeting), with
  `temperature: 0` and a fixed `seed`.

**Never weaken a test to make it pass.** If a test is wrong, fix it in its own
commit and say why. Loosening a tolerance to absorb a regression hides the
regression for good. A test disabled to unblock work gets an issue at the same
time.

## 6. Day-to-day workflow

1. Pick an issue; make sure it lists the behaviours and guards.
2. Branch: `block/<short-name>` (for example `block/transcript-merge`).
3. Run the TDD loop. Commit after each green step.
4. The pre-commit hooks must pass. They check what is being committed, not
   the rest of the working tree, and run `scripts/check.sh` whenever Swift
   code, the package or `Resources/` is staged. CI runs the same hooks and
   the full build and tests on macOS for every push to `main` and every pull
   request.
5. Self-review the diff, then an independent review (a reviewer who has not seen
   the code being written) for anything touching storage, the pipeline or
   permissions.
6. Merge to `main` with a message saying what changed and why. Commit messages
   name no AI tool.

One-time setup after cloning (needs [uv](https://docs.astral.sh/uv/), or
`brew install pre-commit` and drop the `uvx`):

```bash
uvx pre-commit install              # pre-commit and commit-msg hooks
uvx pre-commit run --all-files      # optional: check everything now
```

The hooks check shell scripts with ShellCheck, workflows with actionlint, and
Markdown with Prettier, and fix trailing whitespace and missing final
newlines. The commit-message hook refuses a message that names an AI coding
tool.

### Measuring voice matching on real voices

The voice matcher's threshold (0.70), its margin (0.05), and the rule that
leaves odd samples out of a voice were chosen, not measured. The only voices
to measure them on are a user's own, so the check runs where they are:

```bash
swift run matu-voice-check [meetings-folder] [--names]
```

It reads `personas.json`, changes nothing, and takes each voice sample out
in turn to see whether the matcher still names the person it was tagged as.
It prints how many were right, wrong and unsure, both with every sample
counted and with odd samples left out. It also lists the samples that sound
more like someone else, and the most alike pairs of voices. Without
`--names` people are numbered, so the output can be shared without names.
Run it before and after changing a matching rule.

## 7. Definition of done (per block)

- [ ] The issue's behaviours and guards match what was built.
- [ ] Unit tests, a functional test and a determinism test exist and pass.
- [ ] Every guard on the issue has a test that triggers it.
- [ ] Each test was seen failing before its code was written.
- [ ] Public API has documentation comments (summary, `- Parameters:`,
      `- Returns:`, `- Throws:`, an example where useful).
- [ ] `scripts/check.sh` passes.
- [ ] Any new decision with consequences is explained, with its reasons, in
      the pull request.
- [ ] `CHANGELOG.md` has a line under "Unreleased" if a user would notice.

## 8. Releases

- Semantic versioning: `0.x` until the first-run experience is complete.
- `scripts/bundle.sh` builds `build/Matu.app` (release build, `Info.plist`,
  signature from the local "Matu Local Code Signing" certificate). Run
  `scripts/make-signing-cert.sh` once per Mac to create it; macOS asks for your
  login password to trust it. With it, permissions granted once survive a
  rebuild. An ad-hoc signature would not: its requirement is the build's hash,
  so macOS silently treats each rebuild as a new app while System Settings
  still shows the old grant. The build stops if the certificate is missing.
- Before tagging: live adapter tests pass (`MATU_LIVE=1 scripts/check.sh`,
  with Ollama and LM Studio running) and `CHANGELOG.md` is updated.

To release version 0.2.0:

1. Set `VERSION` in `scripts/bundle.sh`, `MCPServer.serverVersion`, and the
   server version in `Tests/MatuCoreTests/Fixtures/mcp/session.expected.jsonl`
   to `0.2.0`.
2. In `CHANGELOG.md`, rename "Unreleased" to `## [0.2.0] - <date>` and start
   a new empty "Unreleased" above it.
3. Run `scripts/release-notes.sh 0.2.0`. It fails, saying what is wrong, if
   the versions disagree or the section is missing or empty.
4. Commit, then tag and push: `git tag v0.2.0 && git push origin v0.2.0`.

The Release workflow then runs CI, builds the app with
`MATU_SIGN=adhoc scripts/bundle.sh`, and publishes `Matu-0.2.0.zip` with its
SHA-256 checksum as a GitHub release, using the changelog section as the
notes. A tag with a suffix, such as `v0.2.0-beta.1`, becomes a prerelease.

Release builds are ad-hoc signed and not notarized, because the project has
no Apple Developer ID yet. macOS therefore blocks the first open until the
user chooses Open Anyway in System Settings → Privacy & Security, and it
asks for the microphone and screen-audio permissions again after each
update.
