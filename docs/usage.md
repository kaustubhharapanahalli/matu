---
type: Guide
title: Matu — user guide
description: How to set Matu up and use it day to day, from recording a call or a room to reading, searching, tagging and asking about meetings, with every Settings section explained.
resource: docs/usage.md
tags: [matu, guide, usage]
timestamp: 2026-12-03T20:00:00Z
---

# Using Matu

Matu lives in the menu bar. It has no Dock icon until you open the
library, Settings or People, and then it shows in the app switcher (⌘-Tab)
until you close them.

## First-run setup

### 1. Speech model

Open **Settings** from the menu bar. Under **Transcription & recording**,
pick your **Language** and click **Download speech model**. This is Apple's
on-device model; transcription never leaves the Mac. Matu never switches
to another language on its own, so a meeting recorded without the model
fails with "Speech model not installed".

### 2. A model server for summaries

Summaries come from a model server running on this Mac. Any server with an
OpenAI-compatible `/v1` interface works: Ollama, LM Studio or
`mlx_lm.server`. Ollama is the default because it runs in the background, so
no app has to be open when a meeting ends.

To use Ollama:

1. Install Ollama from [ollama.com](https://ollama.com) and start it.
2. Make a model with the context Matu expects. The default name is
   `gemma4:26b-a4b-32k`. Write a file called `Modelfile`:

   ```text
   FROM <an Ollama model name, or the path to a .gguf file>
   PARAMETER num_ctx 32000
   ```

   and run `ollama create gemma4:26b-a4b-32k -f Modelfile`. If you already
   have the model as a GGUF file in LM Studio, `FROM` can point at that
   file, for example
   `FROM ~/.lmstudio/models/lmstudio-community/gemma-4-26B-A4B-it-GGUF/gemma-4-26B-A4B-it-Q4_K_M.gguf`.

3. In **Settings → Summaries · local model**, keep the **Ollama** server,
   click **Test**, and pick the model from **Pick from the server's list**.

Any other model works too: pick it from the list. Matu never picks a model
for you, and a model the server does not have is an error, not a silent
substitute. **Context length (tokens)** is the most Matu will plan for.
With Ollama it is an upper bound: the `num_ctx` in the Ollama model decides,
and Matu splits a long meeting to fit whatever the model really has.

With LM Studio, Matu loads the model at the context in Settings itself.
With both, Matu unloads a model it loaded as soon as it is done with it,
after a summary, a question or a follow-up email, so the memory is free for
other apps. A follow-up question then waits for the model to load again. A
model you loaded yourself is left alone.

**Find servers on this Mac** looks for model servers already running here.

### 3. Permissions

macOS asks for the **Microphone** on the first recording. Online calls also
need **Screen & System Audio Recording**, which is how Matu hears the
other side. **Calendar** is optional. Settings → **Permissions** shows each
one with **Open System Settings**. A build from source is signed ad hoc, so
macOS asks again after each rebuild.

## Recording

Open the menu bar icon. There are two record buttons:

- **Record call** records the microphone and the call app's audio on separate
  tracks. When a call app is running, this button is filled and names it;
  **Call audio** lets you correct which app is recorded.
- **Record in person** records the microphone only, for a meeting in a room.

⌘⇧R starts the filled button. **Template** chooses how the summary is laid
out; it is filled in from the calendar event's title when the calendar is on.

While recording you can **Pause**, **Resume** and **Stop**. **Mark** (⌘⇧M)
marks a moment so the summary can find that part of the transcript. **Copy
consent message** copies the message from Settings to paste into the call
chat.

### The notepad

The notepad opens when recording starts (Settings: **Show the notepad when
recording starts**), or with **Show notepad**. Type notes as the meeting
goes. The time beside each line is when you typed it, and the summary uses
your lines as headings to fill out. **Float above other windows** keeps the
notepad on top of the call. Notes typed while not recording have no time.

### "Record this call?"

When a call app or a browser starts using the microphone while Matu is
idle, a notification asks **Record this call?** with a **Record call** button.
Turn it off in Settings: **Ask to record when a call starts**.

### After you stop

Matu transcribes each track on the Mac, labels the microphone **Me** and
the call **Others**, and sends the text to the model server for a summary. A
notification appears when it is ready. If the model server is off, the
transcript is still saved and you can summarise later.

Wear headphones on calls, so your microphone does not pick up the other side.

## Phone recordings

Record on your iPhone with Voice Memos or any recorder, then share the
recording and choose **Save to Files → iCloud Drive → Matu Inbox**. Matu
imports it as an in-person meeting, then moves the file to the `Imported`
folder inside the inbox. A file that cannot be imported goes to `Failed`.

The inbox is on by default. Turn it off or move it in Settings → **Phone
recordings** (**Import recordings from the inbox folder**, **Inbox folder**).

You can also import any audio or video file from the library with **Import
audio or video file…**.

## The library

Open **Library** from the menu bar.

- **Search meetings** searches titles, notes, transcripts and summaries. The
  sidebar filters show **All**, **Calls**, **In person** and **Open
  actions**, the meetings with action items not yet ticked off.
- **Summary** shows the page the model wrote: an overview, who took part,
  the action items, your notes filled out, then each topic discussed with its
  key points and times, then the template's other sections. Tick off action
  items, **Copy as checklist**, or **Show my raw notes** to hide the model's
  text and see only what you typed. A meeting still called by its default
  name takes the title the model suggests the first time it is summarised. **Summarise again** runs the summary from the saved
  transcript, for example after you change the model or tag who spoke.
- **Transcript** shows who said what, with times. Double-click a line to play
  from there. The player bar has a scrubber, **Playback speed**, and **Which
  side of the call to hear**. **Find in transcript** searches this meeting.
- The pencil beside the title renames the meeting. Right-click a meeting in
  the list for **Show in Finder** and **Move to Trash**.

### Who spoke

**Tag who spoke** opens the Who spoke sheet. Choose who is on each track, or
select single lines and tag them as someone else. Tags are kept with this
meeting and used when it is summarised; the transcript file is not changed.
**Save and summarise again** applies the tags to the summary straight away.

With **Recognise voices** on (see Settings below), the sheet lists each voice
found in the meeting with its speaking time and longest line. Tag a whole
voice in one choice. Saving keeps a sample of that voice, so later meetings
suggest "Sounds like …", which you **Accept** or change. Matu only ever
suggests a name; it never names a voice it has not heard tagged.

### People

**People** (in the menu bar and in Settings) is the list of people you tag.
Each has a name, a **Role** and **Notes**; the name and role go into
summaries. **Merge into** moves every tag of one person to another.
**Delete** removes a person; lines tagged with them go back to the track's
name.

### Ask this meeting

**Ask this meeting** opens a panel beside the meeting. Ask a question in
plain words; the local model answers from this meeting's transcript, notes
and summary only. The times it cites link to the transcript, and you can ask
follow-up questions.

### Follow-up email

**Draft follow-up** writes a follow-up email from the meeting with the same
local model. **Copy** it into your mail app; Matu sends nothing.

## Settings

| Section                         | What it holds                                                                                                                                                                        |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Appearance                      | **Theme**: Light (the default), Dark or Match system.                                                                                                                                |
| Summaries · local model         | **Server**, **Address**, **Model**, **Test**, **Context length (tokens)**, **Find servers on this Mac**. The meeting text is sent only to this address.                              |
| Summary templates               | Built-in templates (General, Advisor sync / 1:1, Stand-up, Interview, Lecture / seminar). **Edit prompt** changes sections and instructions; **New template…** and **Make default**. |
| Transcription & recording       | **Language**, **Download speech model**, **Microphone**, the notepad and call-prompt switches, and the **Start / stop** and **Mark** shortcuts.                                      |
| Calendar, consent & other tools | **Use my calendar** to fill in title, attendees and template; **Name the other person on one-to-one calls**; the **Consent message**.                                                |
| People                          | **Open People**; **Recognise voices** and **Download voice models** (about 22 MB, downloaded only when you click).                                                                   |
| AI tools (MCP)                  | **Copy setup command** or **Copy JSON** to let an AI tool read your meetings.                                                                                                        |
| Storage                         | **Meetings folder** (`~/Meetings` by default) and **Keep audio**: Forever, or delete the audio after 7, 30 or 90 days. Transcripts and summaries are kept.                           |
| Phone recordings                | The inbox switch and folder.                                                                                                                                                         |
| Permissions                     | Microphone, Screen & System Audio Recording, Calendar.                                                                                                                               |

**How Matu works**, at the top of Settings, explains the whole pipeline on
one page.

### Recognise voices

Off by default. When on, Matu splits each recording into voices on this
Mac and suggests who spoke from voices you have tagged before. It needs the
voice models (pyannote segmentation, WeSpeaker and VBx through FluidAudio,
CC BY 4.0), which are downloaded from Hugging Face only when you click
**Download voice models**.

## Letting AI tools read your meetings (MCP)

Matu ships a read-only Model Context Protocol (MCP) server,
`matu-mcp`, inside the app. In Settings → **AI tools (MCP)**, click
**Copy setup command** and run it in Terminal to register it with Claude
Code, or **Copy JSON** for any other MCP client's configuration. The server
offers `list_meetings`, `search_meetings` and `get_meeting`. It runs only
when an AI tool starts it, and it never writes to the meetings folder.

## Where things are kept

Each meeting is a folder of plain files under the meetings folder:
`meeting.json`, the audio (`mic.caf`, and `system.caf` for a call), the notes,
transcript and summary as Markdown with JSON beside them, and `speakers.json`
once you tag who spoke. People are in `personas.json` in the meetings folder.
Settings are in `~/Library/Application Support/Matu/settings.json`.
