# Changelog

All notable changes are recorded here. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versions follow [Semantic Versioning](https://semver.org/).

## Unreleased

## [0.2.0] - 2026-12-09

### Changed

- Summaries are organised by topic. The model now writes a title, the people
  who took part with their roles, and a block for each topic discussed: a
  short summary and labelled key points (for example "Decision" or "Result"),
  each with its time in the meeting. The overview is drawn from the topics.
  The page and `summary.md` show, in order: the overview, People, the action
  items, your notes filled out, Topics, then the template's other sections.
- The built-in templates' prompts are rewritten. Each template now says what
  its meeting type is for and what its topics should cover. An owner is
  given only when the meeting says who, spelled as in the participants list,
  and every time is copied from a transcript line rather than invented. The General template's sections are Decisions, Action
  items and Open questions.
- Search, **Ask about this meeting** and the follow-up email include the
  topics and their key points.

### Added

- A meeting still called by its default name ("Meeting", "Call", or "Name
  call") takes the title the model suggests the first time it is summarised.
  A title you typed, a calendar event's title, and **Summarise again** leave
  the title alone.

### Notes

- The longer prompt needs a context of about 2,400 tokens or more to
  summarise; the default (32,000 tokens) is far above that.
- Summaries saved by earlier versions, with no topics or people, still open
  and display as before.

## [0.1.1] - 2026-12-08

### Fixed

- A recording no longer stops when the microphone changes, for example when
  AirPods connect or a headset is unplugged. Matu reopens the new microphone
  and keeps recording; the seconds the switch took are saved as silence, so
  your voice stays in step with the call audio and your notes. A recording
  stops only if no microphone can be opened at all.
- When a recording does stop on an error, Matu now saves its length and your
  notes, and the message says the audio up to then is kept ("Recording
  stopped early") rather than that it could not be saved.

## [0.1.0] - 2026-12-07

The first release. Same as 0.1.0-beta.1, which was published to test the release workflow.

### Added

- Continuous integration: every push to `main` and every pull request runs the pre-commit hooks on all files and the full build and tests on macOS.
- Pre-commit hooks (`.pre-commit-config.yaml`) that check exactly what is being committed: ShellCheck, actionlint, Prettier, whitespace and file checks, `scripts/check.sh` when Swift code is staged, and a commit-message check. They replace `.githooks/`.
- A release workflow: pushing a `v*` tag runs CI, builds an ad-hoc signed `Matu.app`, and publishes it as a zip with its SHA-256 checksum on GitHub, with the changelog section as the notes. `scripts/release-notes.sh` checks that the versions and changelog agree first.
- Ollama is the default model server, with `gemma4:26b-a4b-32k` (Gemma 4 26B A4B with a 32,000-token context) as the default model. Ollama runs in the background, so no app has to stay open for a summary. Matu reads the context Ollama runs the model with and plans for it, and frees the model after use as with LM Studio. A saved LM Studio choice is kept.
- Phone recordings: Matu watches an inbox folder, iCloud Drive/Matu Inbox by default. A recording saved there from an iPhone (Share → Save to Files) is imported as an in-person meeting and processed, then moved to `Imported/`, or to `Failed/` if it cannot be imported. It can be turned off or moved in Settings → Phone recordings.
- A Theme setting (Light, Dark or Match system) in Settings → Appearance. It is Light by default, whatever macOS is set to.
- When a call app or browser starts using the microphone while Matu is idle, a notification asks "Record this call?" with a "Record call" button. It can be turned off in Settings ("Ask to record when a call starts").
- "Recognise voices" (off by default): splits each recording into voices on this Mac with the pyannote, WeSpeaker and VBx models through FluidAudio, and suggests who spoke from voices tagged before. The voice models (about 22 MB, CC BY 4.0) are downloaded only when you click "Download voice models".
- Who spoke lists each voice found in a meeting with its speaking time and longest line, and tags a whole voice as a person in one choice. Saving enrols that voice as the person's sample, so later meetings suggest them.
- While the library, Settings, People or "How Matu works" is open, Matu is in the app switcher (⌘-Tab) and the Dock; with only the menu open it stays a menu-bar app.
- Matu unloads the model it loaded in LM Studio once it is done with it: as soon as a summary, question or follow-up email is done, so the memory is free for other work. A model loaded some other way is left alone.
- Matu loads the chosen model in LM Studio with its own context size before each summary and question, through LM Studio's native interface, instead of relying on LM Studio's 4,096-token default.
- The Matu logo: ಮಾತು (maatu, "talk" in Kannada) drawn as one connected "ma", with people talking at its line ends. It is `Resources/AppIcon.icns` in the bundle, and the menu bar shows the word with Me as an 18-point vector template image when idle. The sources are in `Resources/Logo/`.
- Header metadata as quiet pills (`MeetingHeaderPills`), and the recorder's calendar callout with an "Allow access" or "Open System Settings" button (`CalendarCallout`).
- A scrubber in the transcript's player bar.
- Personas: a book of people in `personas.json`, per-meeting speaker tags in `speakers.json` (tracks and single lines, transcript untouched), names in transcript.md, the screenplay, Markdown copy and MCP, a participants list and owner resolution in the summary prompt, tag suggestions from calendar and earlier meetings, a People view, and a voice-matching port that only proposes.
- A user guide (`docs/usage.md`) for setup and everyday use.
- Development process.
- Core data model (`Speaker`, `TranscriptSegment`, `CaptureMode`, `MeetingStatus`, `Meeting`).
- Paper redesign: vendored tokens and bundled Inter and IBM Plex Mono, light and dark themes with tested contrast, a 600-point summary page with margin times, a screenplay transcript, an Ask inspector, two record buttons, a timed notepad gutter, failure notices with fixes, and icons drawn for Matu.

### Changed

- The menu's Library, People, Settings and Quit buttons show only their icons, with the name on hover, so the row no longer wraps.
- The default context is now 32,000 tokens instead of 8,000, so a reasoning model has room to answer after it thinks. At 8,000 a summary could fail with "no answer text after removing reasoning".
- Summaries and "Ask this meeting" plan with five sixths of the context, because the token estimate ran about 9% short of Gemma 4's count, and count the per-part prompt in each part's budget. When a server still reports that the request is longer than its context, they plan again once at the size it names, or half. New messages: "Model loaded with too little context" and "Model could not be loaded".
- Licensed under the Apache License, version 2.0 (`LICENSE`, `NOTICE`), with a contributor licence agreement (`CLA.md`), contribution guide (`CONTRIBUTING.md`) and name and logo policy (`TRADEMARKS.md`).
- The speech test clips are made with `say` at test time instead of being committed, because Apple's licence does not allow the system voices' output to be redistributed; `scripts/make-fixtures.sh` is gone.
- Calmer screens after the Paper redesign: explanatory notes removed from the views (now tooltips and accessibility hints); buttons at the guide's 8 by 16 point padding with 8 points between icon and word; all page actions as accent links that wrap; the Overview as an unlabelled lead paragraph; more space between sections; a sidebar filter that no longer squeezes "Open actions"; every playback control in one player bar, with the Find field under the title.
- Empty template sections are left out of the summary page instead of showing a bare label.
- Menu bar: "Library" and "Settings" lose their "…", and Quit has the power icon.

### Fixed

- "Ask this meeting" no longer throws away a correct answer when the model writes its cited times without quotes, as `[02:19]` instead of `"02:19"`. Gemma 4 E4B in LM Studio did this every time, copying the transcript's form.
- A summary whose model kept generating no longer ends, after ten minutes, with "Could not reach the model server" while the server is running. Every summary request now caps the answer at the room the plan leaves for it, an answer cut off at that cap says so, and a server that does not answer in time is reported as too slow rather than unreachable.
- Importing an audio file no longer blocks Swift's shared thread pool while it decodes. With several imports at once, every thread waited on the others and nothing finished; this froze the test run on the 3-core CI runner.
- With Ollama, Matu now turns the model's reasoning off (`reasoning_effort: "none"`). Gemma 4 26B otherwise reasoned past the answer limit on a 23-minute meeting without answering; with reasoning off it summarised the same meeting in 36 seconds.
- Replacing the notepad's text (as a finished or failed summary does) could set an empty selection, which AppKit rejects with an exception. That exception came seconds before a crash after a failed summary; the selection is now always valid.

## [0.1.0-beta.1] - 2026-12-07

Prerelease of 0.1.0, made to test the release workflow. Its changes are listed under 0.1.0.
