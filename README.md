# Matu: Meeting notes, transcripts, and summaries that never leave your device

A macOS menu-bar app that records meetings — online calls and in person —
transcribes them on the Mac, and summarises them with a local language model.
Audio, transcripts and summaries never leave the machine; the only network call
goes to a model server on localhost (LM Studio, Ollama or `mlx_lm.server`).

**Status:** early and unreleased. There is no signed build yet; build it from source as below. The
[user guide](docs/usage.md) covers everyday use.

## What it does not do

- No meeting bots and no cloud services.
- No names for voices it has not heard tagged: "Recognise voices" (off by
  default) splits a call or room into "Voice 1", "Voice 2"… and only suggests
  who they are.
- No live transcript: the transcript is made after you stop.
- No sending: follow-up emails are drafted for you to copy, never sent.

## Privacy

- Recording, transcription, voice recognition and search run on this Mac.
- The meeting text goes only to the model server address in Settings, which
  is on localhost by default.
- Matu downloads two things, each only when you click: Apple's speech
  model, and the voice models (about 22 MB from Hugging Face) for "Recognise
  voices".
- The calendar is read on this Mac and nothing is uploaded.
- Meetings are plain files in `~/Meetings`, yours to back up or delete.

## Requirements

- macOS 26 or later on Apple silicon
- Swift 6.2 or later (the Command Line Tools are enough; full Xcode is not
  required)
- A local OpenAI-compatible model server for summaries, such as
  [Ollama](https://ollama.com), with a model that fits your Mac's memory

## Build and install

There is no signed release yet. Build the app from source:

```bash
scripts/make-signing-cert.sh # once per Mac: a local code-signing certificate
scripts/bundle.sh            # release build -> build/Matu.app
cp -R build/Matu.app /Applications/
open /Applications/Matu.app
```

Matu runs in the menu bar and has no Dock icon. Before the first
recording:

1. Install the speech model for your language. Open Settings from the menu
   bar and click "Download speech model".
2. Start a model server on this Mac. Ollama is the default; LM Studio and
   `mlx_lm.server` work too. In Settings, click "Test" and pick a model from
   the list. The default model, `gemma4:26b-a4b-32k`, is made with the
   Modelfile described in the [user guide](docs/usage.md) ("A model server
   for summaries").
3. macOS asks for the microphone on the first recording. For online calls it
   also asks for Screen & System Audio Recording.

The build is signed with the local certificate that
`scripts/make-signing-cert.sh` creates (macOS asks for your login password
once to trust it). That keeps the permissions across rebuilds; the
certificate never leaves your Mac.

To let Claude Code or another Model Context Protocol (MCP) client read your
meetings, copy the setup command from Settings → "AI tools (MCP)". It points
at `Matu.app/Contents/MacOS/matu-mcp`.

## Develop and test

```bash
uvx pre-commit install   # once per clone: the checks below run before each commit
scripts/check.sh         # build, tests, markdown formatting (use this, not bare `swift test`)
```

CI runs the same checks on every push and pull request. Releases are built
by GitHub Actions from a version tag; see "Releases" in the
[development process](docs/DEVELOPMENT.md).

## Documentation

- [User guide](docs/usage.md) — setup and everyday use
- [Development process](docs/DEVELOPMENT.md) — phases, test-driven workflow,
  definition of done
