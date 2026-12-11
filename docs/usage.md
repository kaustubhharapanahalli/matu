---
type: Guide
title: Matu — user guide
description: How to set Matu up and use it day to day, from recording a call or a room to reading, searching, tagging and asking about meetings, with every Settings section explained.
resource: docs/usage.md
tags: [matu, guide, usage]
timestamp: 2026-12-10T18:00:00Z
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

For meetings that mix Kannada or Hindi with English in the same sentence,
choose **Kannada and English (India)** or **Hindi and English (India)**. The
transcript keeps the English words and writes the Kannada or Hindi words in
Latin letters by how they sound, for example "ivattu navu sprint backlog
review maadona". The summary is written in English. These two options have
only been tried on synthetic speech so far; mixed speech is harder to
recognise than one language, so expect more misheard words.

### 2. A model server for summaries

Summaries come from a model server running on this Mac. Any server with an
OpenAI-compatible `/v1` interface works: Ollama, LM Studio or
`mlx_lm.server`. Ollama is the default because it runs in the background, so
no app has to be open when a meeting ends.

To use Ollama:

1. Install Ollama from [ollama.com](https://ollama.com) and start it.
2. Get a model. In **Settings → Download models** (shown when the server is
   Ollama), click **Download** beside one of the suggested models:
   - **Gemma 4 26B** (`gemma4:26b-a4b`, 16 GB): the best summaries; needs
     about 17 GB of free memory while it summarises.
   - **Gemma 4 12B** (`gemma4:12b`, 7.7 GB): faster and needs about 7 GB, so
     it fits beside other apps; slightly weaker on names and numbers.

   **Other model** downloads any name from
   [ollama.com/library](https://ollama.com/library), such as `qwen3:8b`.
   The bar shows the download's progress, and **Stop** ends it. A suggested
   model you already have, also as a variant made from it such as
   `gemma4:26b-a4b-32k`, is shown as installed instead of offered again. A
   downloaded model uses Ollama's own default context; for `gemma4:12b` that
   was 32,768 tokens when measured with Ollama 0.40.21.

   Or make a model with a set context yourself. The default name is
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
   A downloaded model is never chosen for you.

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

⇧⌘R starts the filled button. **Template** chooses how the summary is laid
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

Matu transcribes each track on the Mac, one after the other, labels the
microphone **Me** and the call **Others**, and sends the text to the model
server for a summary. By default it transcribes gently, on the efficiency
cores, so your other apps stay quick, and moves to full speed once the Mac
has been idle for 5 minutes. A notification appears when the summary is
ready. If the model server is off, the transcript is still saved and you can
summarise later.

By default the summary also waits until the model fits in free memory, so
loading it does not slow your other apps. The meeting then shows
**Transcript ready**, the reason it is waiting, and **Summarise now**. Matu
checks again every minute and summarises it as soon as it can. See
[Processing speed and when to summarise](#processing-speed-and-when-to-summarise).

Wear headphones on calls, so your microphone does not pick up the other side.

### Who was here?

When a recording stops, Matu asks **Who was here?** before it transcribes.
You are listed first, then the calendar's attendees, then people from
earlier meetings with the same calendar event or title. Tick everyone who
was there. To add someone else, start typing their name: people saved in
**People** whose names match appear under the box, and clicking one adds
them. **People** next to the box lists everyone saved who is not ticked
yet. A name nobody has, typed and added with **Add**, becomes a new person
in **People**. **Confirm** saves the list with the meeting and starts
transcribing; **Skip**, or closing the window, transcribes without it. If
nobody answers within 10 minutes, Matu goes on without the list.

The answer is used in three places:

- **Voices.** With **Recognise voices** on, Matu listens for exactly that
  many voices: everyone ticked in a room, everyone but you on a call's
  **Others** track. Each voice goes to the person present it sounds most
  like, among people whose voices you have tagged before. When one voice
  and one person are left over, they go together.
- **One other person.** On a call with only one other person ticked, every
  **Others** line is theirs, with or without **Recognise voices**.
- **The summary.** Everyone ticked is listed among the people who took
  part, even if they did not speak, and the model is given their names and
  roles.

A line you tag yourself in **Who spoke** always wins over these. If a
meeting like this one used a template before and this one has none, that
template is chosen. Turn the question off with **Ask who was here after
recording** in Settings. A meeting's page shows who was there in its
**People** panel, or **Nobody marked as here**. To answer later, or change
the answer, click **Edit** and then **Add** (or **Who was here?**) there,
choose **Who was here?…** in the **⋯** menu, or right-click the meeting in
the library. From the library, **Save** changes only the names; **Save and
process again** also transcribes and summarises the meeting again.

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
  name, such as "Zoom call", takes the title the model suggests each time it
  is summarised. A title from the calendar or one you typed is kept.
  **Summarise again**, at the foot of the summary, runs the summary from the
  saved transcript with the template you pick, for example after you change
  the model. An action item's owner is a chip; a dashed chip with "?" means
  the summary named someone you did not tick as present.
- **Transcript** shows who said what, with times. Double-click a line to play
  from there. Click a speaker's name to fix who said those lines (see
  [Who spoke](#who-spoke)). The player bar has a scrubber, **Playback speed**, and **Which
  side of the call to hear**. **Find in transcript** searches this meeting.
- The pencil beside the title renames the meeting. The **⋯** menu in the
  toolbar has **Copy Markdown**, **Draft follow-up…**, **Show in Finder**,
  **Tag who spoke…**, **Who was here?…** and **Move to Trash**; the
  **Meeting** menu in the menu bar has the same actions with shortcuts.
  Right-click a meeting in the list for **Who was here?…**, **Show in
  Finder** and **Move to Trash**.

### Who spoke

There are three places to say who spoke. Names show in the summary at once;
the transcript file is not changed.

- **The People panel** on the summary tab lists each voice on the call with
  a play button and a name picker. The play button plays that voice's
  longest line, up to 8 seconds, and becomes a stop button while it plays.
  A name Matu guessed ends in "?"; click
  **Accept** to keep it.
- **In the transcript**, click a speaker's name. **Who said this?** covers
  that line and the lines under it; press a number for one of the people
  present, pick from **Others in People**, or type a new name. Tick **Also
  the N other lines in** that voice to fix it everywhere. A name Matu guessed
  is underlined with dots.
- **Tag who spoke** (⇧⌘T, or the **⋯** menu) opens a sheet: choose who is on
  each track and each voice, or select lines (shift-click for a range) and
  press a number. **Save & summarise** also summarises again.

With **Recognise voices** on (see Settings below), the sheet lists each voice
found in the meeting with its speaking time and longest line. Tag a whole
voice in one choice. Saving keeps a sample of that voice, so later meetings
suggest "Sounds like …", which you **Accept** or change. Matu names a voice
by itself only for a meeting where you answered **Who was here?**, and only
as one of the people you ticked (see [Who was here?](#who-was-here)). Once
you have answered, "Sounds like …" also suggests only the people you
ticked.

A person's voice is the average of their samples, leaving out any sample
marked **Doesn't sound like the others** (see People below), so one wrong
tag does not pull their voice towards someone else. When Matu keeps a
sample, it leaves out turns shorter than a second if longer ones are there,
and turns that sound unlike the rest of that voice.

### People

**People** (in the menu bar and in Settings) is the list of people you tag.
Each has a name, a **Role** and **Notes**; the name and role go into
summaries. The pencil beside the name edits all three. Under them, **Voice** says how many samples of the person's voice
Matu keeps and where it last heard them, or **Not learnt yet**, and lists
the meetings they were at. **Play a sample** plays one line you tagged as
the person (the round button on the voice card), up to eight seconds, from the newest meeting whose audio is
still kept, so you can hear whether Matu learnt the right voice. Matu keeps
no separate copy of a voice: if the audio of every meeting with a sample has
been deleted, the card says there is nothing to play. Your own recording,
below, is the one exception.

**Checking the samples.** Under the voice, the card lists each meeting a
sample came from, newest first, with a small play button for the line it was
learnt from. With three or more samples, Matu compares each one with the
rest and marks any that is much less alike **Doesn't sound like the others**,
listed first. That mark is a hint, not a verdict: a sample from a noisy room
can be marked while still being the right person. If a sample is someone
else, click **Not** _name_. That removes the person's tag from that voice in
that meeting and saves, so the sample is gone and saving the meeting again
does not bring it back. The voice then shows in the meeting as untagged, to
tag as whoever it really was. A sample whose meeting was deleted is just
removed. **Forget voice…** (also in the ⋯ menu) removes all of a person's
samples at once; their tags in meetings stay, so saving a meeting's tags
again learns from it again.

In the ⋯ menu beside the name, **Merge into**
moves every tag of one person to another, and **Delete** removes a person; lines tagged with them go back to the track's
name.

**Your own voice.** On a call your microphone track is you, so Matu never
needs your voice there. An in-person recording has one microphone for the
whole room, so Matu can only name your lines if it knows your voice. On the
**Me** card, **Record my voice…** opens a short passage to read aloud: click
**Record**, read it at your usual pace (about 20 seconds; Matu needs at
least 8), then **Stop**. Matu learns your voice with the same voice model it
uses for meetings and keeps it as a sample of Me. The button needs the voice
models; until they are downloaded the card offers the download instead.
Once Me has samples, the card shows how many, **Play a sample** plays your
newest recording, **Record again…** adds another (Matu keeps samples from your five
newest recordings, and the audio of only the newest), and **Forget my voice** removes every voice sample of Me,
from recordings and from lines you tagged as Me, and deletes the recording.
Nobody else's samples change. Matu suggests Me only for voices in a room
recording, never for the other side of a call. Tagging one of your own room
lines as Me also teaches Matu your voice.

### Ask this meeting

**Ask this meeting** opens a panel beside the meeting. Ask a question in
plain words; the local model answers from this meeting's transcript, notes
and summary only. The times it cites link to the transcript, and you can ask
follow-up questions.

### Follow-up email

**Draft follow-up** writes a follow-up email from the meeting with the same
local model. **Copy** it into your mail app; Matu sends nothing.

## Settings

Settings has six panes, chosen in its sidebar.

| Pane              | Section                         | What it holds                                                                                                                                                                                                                                |
| ----------------- | ------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| General           | Appearance                      | **Theme**: Light (the default), Dark or Match system.                                                                                                                                                                                        |
| General           | Calendar, consent & other tools | **Use my calendar** to fill in title, attendees and template; **Name the other person on one-to-one calls**; the **Consent message**.                                                                                                        |
| General           | Phone recordings                | The inbox switch and folder.                                                                                                                                                                                                                 |
| Recording         | Transcription & recording       | **Language**, **Download speech model**, **Microphone**, the notepad and call-prompt switches, and the **Start / stop** and **Mark** shortcuts.                                                                                              |
| Recording         | Permissions                     | Microphone, Screen & System Audio Recording, Calendar.                                                                                                                                                                                       |
| Summaries         | Summaries · local model         | **Server**, **Address**, **Model**, **Test**, **Context length (tokens)**, **Find servers on this Mac**. The meeting text is sent only to this address.                                                                                      |
| Summaries         | Download models                 | Shown for Ollama: **Download** for Gemma 4 26B and Gemma 4 12B, **Other model** for any library name, a progress bar and **Stop**.                                                                                                           |
| Summaries         | Processing speed                | **Work**: gently on the efficiency cores, gently until the Mac is idle (the default), or full speed; and **Idle for**.                                                                                                                       |
| Summaries         | When to summarise               | **Summarise**: right after transcription, when the Mac is idle, after a set time, or between two times; and **Wait until the model fits in free memory** (on by default).                                                                    |
| Summaries         | Summary templates               | Built-in templates (General, Advisor sync / 1:1, Stand-up, Interview, Lecture / seminar). **Edit prompt** changes sections and instructions; **New template…** and **Make default**.                                                         |
| People & Voices   | People                          | **Open People**; **Ask who was here after recording** (on by default); **Recognise voices** and **Download and turn on** for the voice models (about 22 MB, downloaded only when you click); **Voices learnt** says whose voices Matu knows. |
| Privacy & Storage | Storage                         | **Meetings folder** (`~/Meetings` by default) and **Keep audio**: Forever, or delete the audio after 7, 30 or 90 days. Transcripts and summaries are kept.                                                                                   |
| Advanced          | AI tools (MCP)                  | **Copy setup command** or **Copy JSON** to let an AI tool read your meetings.                                                                                                                                                                |

**How Matu works**, at the foot of the Settings sidebar and in **Help**,
explains the whole pipeline on one page.

### Processing speed and when to summarise

Transcribing a long call at full speed can make the rest of the Mac slow to
respond. **Processing speed** runs Matu's own work, transcribing and finding
voices, on the efficiency cores instead. On a 23-minute call measured on an
M1 Max, that kept the worst delay in other apps to about 30 ms instead of
about 300 ms, and the transcription took about 285 seconds instead of 32.

- **Gently, on the efficiency cores**: always gentle.
- **Gently, full speed when the Mac is idle** (the default): gentle while
  you work. Once there has been no keyboard or mouse input for **Idle for**,
  the run moves to full speed. It does not slow down again when you come
  back. A run that speeds up partway still finishes later than one that ran
  at full speed from the start.
- **Full speed**: as fast as the Mac allows.

This setting does not reach the summary. The model server writes it in its
own process, at its own speed. To keep the summary out of your working time,
choose when it runs under **When to summarise**:

- **Right after transcription** (the default).
- **When the Mac is idle**, for the minutes you choose.
- **After a set time**, until midnight.
- **Between two times**, for example 22:00 to 07:00. A range may cross
  midnight.

**Wait until the model fits in free memory** holds the summary until macOS
reports enough free memory for the model, so loading it does not push your
other apps into swap. A meeting that is waiting says why, keeps its
transcript, and has **Summarise now** to run the summary at once. Waiting
meetings are summarised one at a time, oldest first, and still wait after
Matu quits and opens again.

### Recognise voices

Off by default. When on, Matu splits each recording into voices on this
Mac and suggests who spoke from voices you have tagged before. It needs the
voice models (pyannote segmentation, WeSpeaker and VBx through FluidAudio,
CC BY 4.0), which are downloaded from Hugging Face only when you click
**Download and turn on** in Settings ▸ People & Voices. With the voice models, the answer to **Who was
here?** sets how many voices Matu listens for.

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
once you tag who spoke. People are in `personas.json` in the meetings folder. Your newest voice
recording, if you made one, is
`~/Library/Application Support/Matu/Voice signature/signature.caf`.
Settings are in `~/Library/Application Support/Matu/settings.json`.
