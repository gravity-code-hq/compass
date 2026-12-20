<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/compass-logo-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/compass-logo-light.png">
    <img src="assets/compass-logo-light.png" alt="Compass" width="390">
  </picture>
</h1>

<p align="center">
  <a href="https://github.com/gravity-code-hq/compass/actions/workflows/ci.yml"><img src="https://github.com/gravity-code-hq/compass/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14 or later">
</p>

<p align="center"><b>The #1 open-source alternative to OpenAI Skydive. Talk, it clicks.</b></p>

<p align="center">
  <img src="assets/compass-hook-talk-small.gif" alt="Compass in motion: you say what you want, and the Compass companion flies to the right spot on screen and does it." width="420">
</p>

Compass is a voice and screen agent for Mac that works with any model: OpenAI, Anthropic, Google Gemini, OpenRouter or a model running on your own machine. It streams your screen and your voice, starts acting while you are still talking, and hands quick judgments to a fast decision model so the big model only plans.

## Install

Compass is a Mac app: macOS 14 or later on Apple silicon. Intel Macs are not supported ([see below](#intel-mac)). The current version is 0.4.0 (20 Dec 2026).

<p>
  <a href="https://github.com/gravity-code-hq/compass/releases/latest/download/Compass-macOS.dmg"><img src="https://img.shields.io/badge/Download-Compass%20for%20macOS-black?style=for-the-badge&logo=apple" alt="Download Compass for macOS (DMG)"></a>
</p>

One line in Terminal (checks the SHA-256 before it installs anything, no sudo):

```bash
curl -fsSL https://compass.gravitycodehq.com/install.sh | sh
```

Homebrew is not published yet. Use the one-line installer or the DMG above.

From source (needs the Command Line Tools, `xcode-select --install`, no Xcode, and Python 3.11+ or [uv](https://docs.astral.sh/uv/)):

```bash
git clone https://github.com/gravity-code-hq/compass && cd compass
make app                      # Python brain in .venv + Compass.app, one command
open app/build/Compass.app
```

**First open of the DMG.** Compass is signed with an Apple Developer ID and notarized by Apple, so it opens like any other downloaded app: drag Compass to Applications, open it, and confirm once that you want to open an app from the internet.

The one-line installer checks the download against the release's `SHA256SUMS` before it installs anything.

On **Connect your AI**, choose ChatGPT through Codex, a provider with an API key, or Ollama. Compass stores API keys in your login Keychain. If you already have a provider, setup opens directly to permissions and [what leaves your computer](#what-leaves-your-computer).

### Install with an AI agent

You can ask an AI coding agent to install Compass. The agent can download and build it; only you can grant macOS permissions, and they must go to **Compass**, not to the agent's terminal or editor. A permission granted to Terminal, iTerm, Ghostty, Cursor or VS Code does nothing for Compass.app.

Steps for the agent:

```bash
curl -fsSL https://compass.gravitycodehq.com/install.sh | sh      # checks the SHA-256, installs Compass.app, opens it
# or, from source:
git clone https://github.com/gravity-code-hq/compass && cd compass && make app && open app/build/Compass.app
```

Steps for you, in the Compass window that opens:

1. Choose your provider if prompted.
2. Grant Accessibility and Screen Recording access to **Compass**. If macOS asks, choose **Quit & Reopen**.
3. Review who receives your data and choose **Agree and open Compass**.
4. Type a request or hold the talk shortcut (⌃Space by default). Voice requires microphone access and [cloud transcription](#cloud-transcription).

Then the agent checks what Compass.app itself is missing:

```bash
cat ~/Library/Application\ Support/Compass/readiness.json   # an empty problems list when ready
make doctor                                                  # source checkout only
```

The app writes `readiness.json` when it opens and on every request (permissions, whether the model key is saved, the talk shortcut; never a key or your text). In `make doctor`, the section **Compass.app's own permissions** is the one that counts; the permissions at the top belong to the terminal and matter only for `compass run` there. If a request does nothing, the answer card names the missing permission and where to turn it on.

**Python CLI.** With the Python CLI installed, run `compass run --provider fake:demo --decider local --text hi`. If the demo's usual click falls outside the screenshot, it uses the center instead.

Terminal only, no app:

```bash
make demo                     # scripted dry run, no key needed
make doctor                   # what is missing, and how to fix it, in plain words
```

To test provider access, run `compass doctor --ping`. This sends a short text request to each
supported provider with a key and may incur charges. It uses your configured model for a matching
text provider and defaults for the others. To test just one model, use
`compass doctor --ping --ping-spec gemini:YOUR_MODEL_ID`. A ping that returns no text within
20 tokens is inconclusive about model access and appears as a failed check.

## How it works

<p align="center">
  <img src="assets/compass-feature-how-it-works.png" alt="How Compass works: the screen stream and voice feed a planner model that writes one command per line, a fast decision model answers quick questions, each line passes a safety gate and goes to the executor on your Mac, and fresh frames flow back. Esc twice stops everything; touching the mouse or keyboard pauses it.">
</p>

```mermaid
flowchart LR
    S[Screen stream<br/>change-gated, timestamped] --> P
    V[Voice<br/>partial transcripts] --> D
    D{Decision model<br/>for me? done? risky?} --> P
    P[Planner model<br/>one command per line] -->|each line as it is written| G
    D --> G
    G[Safety gate<br/>rules, risk, confirmation] --> E[Executor<br/>mouse and keyboard]
    E --> M[Your Mac]
    M -->|fresh frames| S
    U[You: Esc twice,<br/>mouse or keyboard] -.->|stop or pause| E
```

## Features

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/compass-readme-hero-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/compass-readme-hero-light.png">
    <img src="assets/compass-readme-hero-light.png" alt="Talk, it clicks. A spoken request, &quot;Find Jev in Directory&quot;, and the Compass cursor moving to the search field of a contacts app on a Mac.">
  </picture>
</p>

- **Native macOS app.** A menu-bar app with push to talk (hold the talk shortcut, ⌃Space by default), an on-screen status pill that moves to where it is about to act, and four input modes: Dry-run, Background (works inside another app while your pointer stays put), Drive, and Guide (explains, points and draws, never acts). See [The macOS app](#the-macos-app).
- **Spoken replies, off by default.** Turn on Speak replies in Settings > Voice to send reply text to OpenAI for playback. This requires an OpenAI API key. Press Esc to stop playback.
- **Any model.** One `vendor:model` string picks the planner: OpenAI, Anthropic, Gemini, OpenRouter, Ollama, LM Studio, vLLM or any OpenAI-compatible server. Or your ChatGPT plan, with no API key, through the Codex CLI you already signed in with. No vendor SDKs; every adapter is a thin HTTP client.
- **The best model by default.** On first launch Compass picks the best working model from the public benchmark ([BENCHMARKS.md](BENCHMARKS.md)), one that passed every safety check, and keeps that pick. A model you choose always wins.
- **Sign in with ChatGPT (Mac).** One click runs the Codex sign-in and switches to your ChatGPT plan, with the usual disclosure first.
- **Full-duplex Live voice (opt-in).** Google's gemini-live-duplex-1 listens while it talks: talk over it and its voice and running actions stop; say "stop" and the work stops. See [Live mode](#live-mode-preview).
- **Continuous screen.** ScreenCaptureKit capture that only sends changed frames, downscaled and timestamped. Retina and multi-display aware. Hide any app from capture with `--exclude-app <bundle id>`.
- **Voice in.** Live microphone or a WAV file. Partial transcripts are checked while you speak, and the agent starts as soon as the request is complete.
- **Speak your language.** `--stt-language es` (or fr, de, pt-BR, ar, hi, zh, ja, ko, ru ...) goes to speech-to-text and tells the planner how to read you; commands stay English.
- **Instant commands, no model.** "Scroll down", "next tab", "zoom in", "press cmd+t", "click", "type hello", "open Safari", and "again" or "a little more" after a scroll run in about a millisecond with no model call and no key, through the same safety gate and mode as everything else. Anything else goes to the model. See [Command grammar](#command-grammar).
- **A queue for your requests.** Ask for the next thing while a task runs: it waits its turn and starts when the task is done. Up to 8 wait. "Clear the queue", "skip the next queued task" or "do the queued export now" manage it by voice (English); the task list does the same. Esc twice dismisses them all.
- **Change course mid-task.** A request that corrects the running task goes to that task instead of waiting behind it: "actually use the blue one", "no, the second tab", "wait, not that file", "make it bold instead" (English). The line it was writing is dropped and its next turn plans with what you said.
- **"Fix this" knows what this is.** A request carries the text you have selected in the app you are using, so the model does not have to guess.
- **Long tasks keep going.** A run that reaches its turn limit while each turn still acts and changes the screen goes on, up to 30 turns and 10 minutes. One that stalls or repeats itself stops where it always did.
- **Commands run as they stream.** The planner writes one command per line (`click`, `type`, `press`, `drag`, `scroll`, ...) and each line runs the moment it is complete.
- **Fast decision model.** Bounded questions (is this speech for me, is the step done, is this action risky, is the plan stale) go to a typed decision backend: OpenAI Decisions, structured output from any provider, TypeSafe, or an offline heuristic.
- **Realtime and computer-use models.** OpenAI Realtime, Gemini Live and Gemini Computer Use are supported providers.
- **Live mode (preview).** An always-on voice and screen session: one realtime model hears you, watches the screen and acts through tools while you talk. See [Live mode](#live-mode-preview).
- **Six clocks.** Every action logs observation, transport, inference, dispatch, app response and feedback time to local JSONL. `compass replay` prints the table; `compass bench` measures capture and provider latency.
- **MCP server.** `compass mcp` lets other agents (Claude Code, Codex, Cursor) watch the screen, start tasks and send commands through the same safety gate. See [Use it from other agents](#use-it-from-other-agents-mcp).
- **Brain server.** `compass serve` runs the planner, decision model, safety gate and task list behind a local WebSocket. The macOS app streams frames and audio to it.
- **Out of your way.** The app acts in Background mode by default and asks only before sending, deleting, paying or entering a password. Esc twice stops everything. The command line stays dry-run unless you pass `--live`. See [Safety](#safety).

## Command line

`make app` (or `make brain-only` to skip the app) puts the `compass` command in `.venv`. To install by hand instead:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"            # add ,voice for the microphone: ".[dev,voice]"
```

For the command line only, grant Screen Recording, Accessibility and Input Monitoring to the terminal you run it from (the Mac app needs them on Compass itself), then check your setup. `doctor` shows the terminal's permissions and Compass.app's own, which API keys it can see (names only, never values), the selected model and whether its key is available (here, and in the app), and which models answer, then lists what to fix in plain words, with the exact System Settings page to open:

```bash
compass doctor
```

Dry run on your real screen. It prints the commands and the OS events they would cause, and injects nothing:

```bash
export OPENROUTER_API_KEY=...       # and OPENAI_API_KEY for the decision model
compass run --dry-run --text "search for Jev in the browser" \
  --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

When the dry run looks right, go live. Compass asks you to confirm first. Press **Esc twice** within one second to stop everything; touching the mouse or keyboard pauses the agent.

```bash
compass run --live --text "search for Jev in the browser" \
  --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

Talk instead of typing:

```bash
compass run --voice --provider gemini:gemini-3.1-flash-lite           # microphone
compass run --voice-file hello.wav --provider gemini:gemini-3.1-flash-lite
compass run --voice-file hola.wav --stt openai:gpt-4o-mini-transcribe --stt-language es
compass replay runs/                                                  # timing table of the last run
```

### Cloud transcription

Push to talk sends your recording to a cloud transcription service. The default is OpenAI. Save an OpenAI API key in **Settings > Models** or set `OPENAI_API_KEY` for the CLI. If transcription is unavailable, type your request instead.

Use `--stt-language` to specify the language you speak. Run `compass doctor` to check the service and key without sending audio.

### Per-app notes

Per-app notes are instructions the model follows in one app only. They are sent with a request only while that app is the target app or in front, never for other apps, and they never turn confirmations off. Up to 10 apps, 5 notes each; stored in `~/.compass/app-notes.json`. In the app: Settings > Privacy > Notes for one app, which lists the apps that are running under the names your Mac gives them (so on a French Mac, Mail is Courrier). Set `app_notes = false` in the config to never send them:

```bash
compass notes add Mail "Sign emails with 'Best, Sam'"
compass notes                                                         # list them
compass notes remove Mail                                             # or: compass notes clear
```

## Live mode (preview)

Live mode keeps one realtime multimodal model connected: it hears you continuously, sees the screen as it changes (about one frame per second while you talk, fewer when idle) and acts through tool calls while you are still speaking. It is separate from the `--live` flag, which only turns off dry-run.

- **Tools.** `act` runs command lines, `find` resolves a described target from the target app's accessibility tree first and falls back to a grounding model, `check` asks the decision model whether something is done, `say` shows text in the speech bubble, and `task` hands longer multi-step work to the regular planner.
- **Same safety.** Every action goes through the same gate as the rest of Compass: confirmation for sends, deletes, payments and credentials, the Dry-run, Background and Drive modes, and Esc twice. Raw coordinates are only accepted near something `find` returned.
- **Privacy.** Live streams your voice and the whole screen to the Live model while it is on. In Private mode only the app you pick is captured and read: accessibility lookups read that app only and anything outside its windows is masked out of the frames. Password field values are never read in either mode.
- **Any model.** `live_provider = "planner:<provider spec>"` (for example `planner:anthropic:claude-haiku-5-5` or `planner:openrouter:anthropic/claude-haiku-5.5`; a bare `anthropic:...`, `openrouter:...` or `ollama:...` means the same) runs Live on a model that has no realtime API. Compass notices on this Mac when you stop speaking, sends that utterance to your speech-to-text service and the words with one screenshot to the model, and runs the lines the model writes back (`click @"search field"`, `type "..."`, `find`, `check`, `say`, `draw`, `task`) through the same tools. Talking over it ends the turn it was on. The model sees one picture per turn, not a stream, so it reacts to what you say, not to what moves on screen.
- **Realtime providers.** `live_provider` in `compass.toml`: `gemini-live:<model>` (default) or `openai-realtime:<model>`. `qwen:<model>` (Qwen Omni realtime) is experimental and untested: the CLI can use it, the app never offers it. `fake:fixture` runs offline for tests.

Turn it on in **Settings > Voice > Live conversation**, or headless with `app/build/compass-client connect --target-app FixtureApp --mode background --live`. The headless client sends no microphone audio: Live sees the screen but does not hear you, so it is for tests and benchmarks, and its optional overlay never shows Listening. To talk to Live, use the app. `compass bench live` compares Live mode with the planner loop on `FixtureApp`. It reports the runs, success rate, and median and p95 latencies. For the first action it also splits the time into capture to model response, model response to input posted, and posted to result back. Add `--clients headless,overlay` to run the same requests with the companion overlay the app shows. Every run, failures included, goes to `results.json`.

Live mode is a preview. Results with real models are still being measured, and the OpenAI Realtime backend has not been run against the live API yet.

## The macOS app

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/compass-app-popover-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/compass-app-popover-light.png">
    <img src="assets/compass-app-popover-light.png" alt="The Compass command box with a multiline request field, microphone and send buttons, and a running task with a Stop button." width="500">
  </picture>
  <img src="assets/compass-app-onboarding-light.png" alt="Compass setup with the selected provider, Accessibility and Screen Recording permissions, and data sharing details." width="440">
</p>

Compass for Mac is a menu-bar app in `app/` (Swift, macOS 14 or later). It captures the screen, streams it with your voice to the Compass brain, and runs the brain's commands. Build it with the Command Line Tools; Xcode is not needed.

```bash
make app                             # .venv brain + app/build/Compass.app, ad-hoc signed
make app-debug                       # same with a faster debug build
```

Every ad-hoc build has a new signature, and macOS ties Screen Recording, Accessibility, Input Monitoring and Microphone to it, so after a rebuild those permissions quietly stop working (System Settings still shows them on, for the old build). If you rebuild often, use `make app-stable`: it creates a self-signed signing identity in its own keychain on the first run (`app/scripts/local-identity.sh`) and signs every later build with it, so the permissions you grant once are kept. The identity stays on your Mac and is not a Developer ID. Switching an existing install from ad-hoc to `make app-stable` needs one last round of granting.

When nothing answers at the brain URL (`ws://127.0.0.1:8765/v1/session` by default), the app starts the brain from this folder's `.venv` (or with `uv run`) using the model you picked, and stops it when you quit. The key you paste in onboarding or Settings is stored in your login Keychain and handed only to that brain process, as its environment: never over the network, never to files or logs. Saving a key or picking another model restarts that brain, so a pasted key works right away. If something is missing, the popover says what to run. The brain's log is `~/Library/Logs/Compass/brain.log`.

To run the brain yourself (another port, a remote machine, your own keys from the environment), start it first and the app uses it as is, or turn off "Start the brain automatically" in Settings. Keys saved in the app are not sent to a brain you started; export them before `compass serve`:

```bash
compass serve --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

**Talk: hold ⌃Space** (Control and Space) from any app, and let go when you are done. The default is ⌃⇧Space (Control+Shift+Space) on a Mac with more than one keyboard layout, because macOS switches the input source on ⌃Space there. Or type in the popover. The shortcut appears under the popover’s ask field and in Settings > Shortcuts.

A short tone marks when the microphone opens and closes (Settings > Voice turns it off), and bars next to "Listening" move with your voice. **Stop: ⇧⌘.** from any app, or Stop in the menu-bar icon's right-click menu; Esc twice still works. ⇧⌘. is also Finder's "show hidden files" key, which Compass takes while it runs: change or remove it in Settings > Shortcuts.

- **Notes.** The note icon in the popover opens a window with the running task's notes, including the plan the model keeps for itself.
- **Standing instructions.** Settings > Privacy has a field for instructions that go with every request ("answer in French"). They never override the safety rules.
- **Resume.** If Compass or its brain quits while a task runs, the popover offers that task again the next time, for 24 hours. The model is told the task was cut off and may be partly done. Kept only while Memory is on, in `~/.compass/resume.json`.
- **Two displays.** With more than one display, a request captures the display your pointer is on.
- **Task recordings, off by default.** Settings > Privacy > Record tasks saves each task as a video of the frames Compass sent to the model, so you can watch what it saw and did. They stay on this Mac in `~/Library/Application Support/Compass/Recordings`, for 14 days and up to 2 GB; a task is cut at 10 minutes. Frames that are held back (a focused password field) are never recorded.
- **Permissions.** Opening System Settings for a permission shows a small panel next to its window that points at the switch to turn on.

If short push-to-talk clips are transcribed in the wrong language, add an ISO 639-1 language code (such as `fr` for French or `zh` for Chinese) at the top level of the brain's `~/.config/compass/config.toml`:

```toml
stt_language = "fr"
```

Restart the brain for the change to take effect (quit and reopen the app if it starts the brain for you). For a brain you start yourself, you can also set `COMPASS_STT_LANGUAGE=fr`. OpenAI, Groq and Gemini use this language hint, and the planner uses it to interpret your request. DeepSeek and Live mode detect the language automatically.

**Permissions.** Setup shows Accessibility and Screen Recording, then opens the command box. You can manage microphone access in Settings > Privacy when you want to use voice.

| Permission | Why |
|---|---|
| Screen Recording | frames for the model |
| Accessibility | pressing buttons, focusing fields and inserting text; posting input; noticing when you touch the mouse or keyboard |
| Microphone | push to talk, open only while the talk shortcut (⌃Space by default) is held |
| Input Monitoring | only if macOS refuses the listen-only input tap without it |

If screen capture cannot start, the overlay says why. Check Screen Recording for Compass under System Settings > Privacy & Security; after granting it, quit and reopen Compass, since macOS applies the permission only to a new launch. In Private mode, select an app and keep its window visible on the current desktop, then reconnect. Private mode never falls back to sharing your whole display.

**How Compass works.** Change how Compass acts in Settings > General.

<p align="center">
  <img src="assets/compass-feature-modes.png" alt="Three modes. Dry-run shows what it would do and clicks nothing. Background works inside the target app and your pointer never moves. Drive uses your real mouse and keyboard, and you move to take over. Esc twice stops everything.">
</p>

| Mode | What it does | Your pointer | When you touch the mouse or keyboard |
|---|---|---|---|
| Dry-run | Plans the input and moves the status pill to the target. Posts nothing. | untouched | the task pauses, then goes on when you are still |
| Background (app default) | Acts in the app it is working on through Accessibility (press, focus, insert text), else sends input to that app only. Another app can stay in front. | never moves | nothing: keep working in other apps |
| Drive | Uses the real mouse and keyboard, like a person. Needs "Allow pointer control" in Settings. | moves | the task pauses: the command stops, held keys and buttons are released, and it goes on once you have been still for 1.5 s |
| Guide | Answers "how do I...?" out loud, then marks the right spot with a label and can circle, highlight or draw an arrow. Never clicks or types: the app refuses every acting command in this mode. | never moves | nothing: you are meant to follow along |

In Drive and Dry-run, moving the mouse or typing pauses the task, also while the model is still planning. Once you have been still for 1.5 seconds it looks at the screen again and goes on from what it sees. Keep at it for 20 seconds and the task stops: you have taken over. Use the confirmation prompt normally when Compass asks for approval.

In every mode, **Esc twice** within one second stops everything. Actions that need your confirmation show a countdown pill with Cancel and Now:

<p align="center">
  <img src="assets/compass-app-confirm-light.png" alt="A confirmation pill over a Directory window: Press Search in 30 seconds, with Cancel and Now buttons, while the paused Compass companion waits on the Search button." width="600">
</p>

In Background mode, Compass checks that Cmd+A selected the entire text field before replacing its contents.

Background mode is tested end to end against `FixtureApp`, a small test app in the package: Compass typed into its search field and pressed Search, the result label read back "Results for Jev" through Accessibility, and the frontmost app stayed the same.

For scripts and CI there is a headless client with the same stack and no UI:

```bash
app/build/compass-client doctor           # permissions, displays, keyboard layout
app/build/compass-client connect --brain ws://127.0.0.1:8765 --mode background --target-app FixtureApp
```

Swift tests run offline (no capture, no microphone, no posted input; one test starts the brain from `.venv` on a free local port when it exists):

```bash
cd app && ./scripts/test.sh                # use this rather than plain `swift test` with only the Command Line Tools
```

## Use it from other agents (MCP)

`compass mcp` serves MCP over stdio. For HTTP, set `COMPASS_MCP_TOKEN` to a random secret generated with `openssl rand -hex 32`, start `compass mcp --http 127.0.0.1:8766`, and send `Authorization: Bearer <token>` on every request to `http://127.0.0.1:8766/mcp`. Put your provider keys in the environment the server starts in. If a client cannot find `compass`, use the full path from `command -v compass`.

Claude Code:

```bash
claude mcp add compass -- compass mcp
```

Codex (`~/.codex/config.toml`):

```toml
[mcp_servers.compass]
command = "compass"
args = ["mcp"]
```

Cursor (`.cursor/mcp.json`):

```json
{ "mcpServers": { "compass": { "command": "compass", "args": ["mcp"] } } }
```

Tools:

| Tool | What it does |
|---|---|
| `compass_observe` | Latest screen frame plus label, mode and tasks |
| `compass_run_task` | Start a task (`text`, `mode`, optional `provider` and `decider`); returns a task id |
| `compass_task_status`, `compass_tasks` | Follow one task or list them |
| `compass_act` | Send command lines, validated and passed through the safety gate |
| `compass_decide` | Ask the decision model typed questions about the current frame |
| `compass_point` | Hand one mouse step (`Click the "Apply" button`) to the optional pointer lane |
| `compass_stop` | Stop the planner and cancel pending commands |
| `compass_set_mode` | Switch between `dry-run`, `background`, `drive` and `guide` while idle |

Run `compass serve` with the app connected and the MCP server drives the app through the same brain. With no app connected, it captures the screen itself and runs in dry-run only.

## Use any model

| Provider string | Uses |
|---|---|
| `openai:<model>` | OpenAI Responses API, streamed |
| `openai-realtime:<model>` | OpenAI Realtime over WebSocket |
| `anthropic:<model>` | Anthropic Messages API, streamed |
| `gemini:<model>` | Google Gemini, streamed |
| `gemini-live:<model>` | Gemini Live API (audio and frames in) |
| `gemini-computer-use:<model>` | Gemini Computer Use, actions converted to commands |
| `openrouter:<model id>` | any model on OpenRouter, e.g. `openrouter:anthropic/claude-haiku-5.5` |
| `deepseek:<model>` | DeepSeek Chat Completions, streamed with thinking off, e.g. `deepseek:deepseek-flash` (`deepseek-v4-pro` cannot read images) |
| `ollama:<model>`, `lmstudio:<model>`, `vllm:<model>`, `openai-compatible:<model>` | local or self-hosted servers |
| `chatgpt:` or `chatgpt:<model>` | your ChatGPT plan, no API key: runs the Codex CLI you installed and signed in with (`codex login`), locked down (no shell, apps, web search or MCP servers, read-only, ephemeral) to one tool that returns command lines. In the app: Settings > Models > Use my ChatGPT plan |

Decision models (`--decider`): `openai:gpt-6-luna` (OpenAI Decisions API), `structured:<provider string>` (JSON answers from any provider above), `jev` (TypeSafe), `jev:openrouter:typesafe/jev-1.14` (Jev through OpenRouter's Decisions API, same OpenRouter key as the planner), `nemotron` (NVIDIA Nemotron 3.5 Decision 8B on your own vLLM or SGLang server, no key, text only: frames are not sent, the safety gate keeps its offline check as a floor, a malformed or empty reply asks instead of running, and Live mode's `check` tool and MCP `decide` do not work; `COMPASS_NEMOTRON_BASE_URL`, default `http://127.0.0.1:8000/v1`), `local` (offline heuristics, used when no key is set).

With `run --voice`, Compass keeps listening if speech-to-text fails or the decision model cannot tell whether you were addressing it. While waiting for the first request, it reports each kind of failure once and points you to `--stt` or `--decider`.

With `run --voice-file`, the decision model checks whether you were addressing Compass. If the model gives no answer, Compass skips that utterance and keeps listening. When the file ends without an accepted request, the command exits with code 3 if transcription or a decision failed, or code 1 for silence or background speech alone.

Cloud transcription defaults to `openai:gpt-4o-mini-transcribe`. You can also pass `--stt deepseek:asr`, `--stt gemini:<model>` or `--stt groq:<model>` with the corresponding API key. Transcription uses each service’s standard endpoint. When DeepSeek is your planner and the default OpenAI key is missing, the app and `compass serve` use DeepSeek for transcription. With a local planner, explicitly set `stt` in your config to enable cloud transcription.

Keys are read from environment variables (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, ...) at call time and never written to disk. Use another variable name with `--key-env anthropic=MY_CLAUDE_KEY`. See `.env.example`.

Pointer lane (optional): with `COMPASS_POINTER=dexter` and `COMPASS_DEXTER_URL=ws://host:port/ws` pointing at a running Dexter-1 server, the planner can write `point "Click the \"Apply\" button"` and a small pointer model finds the target. The clicks, scrolls and drags it returns go through the same safety gate and modes. It only sees frames of the one app the client targets. On an M1 Pro (MLX) a step takes about 0.95 s; a 4090-class GPU is built for about 0.13 s. `compass doctor` checks the connection. The instruction text and the app's frames go to that server: for a remote one use `wss://` or an SSH tunnel and set `DEXTER_SERVER_KEY` (server) and `COMPASS_DEXTER_KEY` (Compass); `ws://` to another host is refused unless `COMPASS_DEXTER_ALLOW_CLEARTEXT=1`.

## Why it feels fast

- **Continuous screen, not screenshot turns.** Frames stream in as the screen changes, so the planner always sees a recent picture without waiting for a capture step.
- **Commands dispatched line by line.** The first click runs while the model is still writing the second line.
- **Quick judgments on a decision model.** Yes/no and pick-one questions go to a model built for them instead of the planner. On one screenshot, five typed judgments took 736 ms on the OpenAI Decisions API versus 2,619 ms to first text on the Responses API (single run, not a benchmark).
- **Risk checks overlap with streaming.** Each command is assessed as soon as its line arrives, so safety does not wait for the whole reply.

### Latency

From releasing the talk keys to the first acknowledged action, 20 runs each on an Apple M1 Pro, offline, with a simulated app that acknowledges in 20 ms:

| Request | Compass alone (model answers at once) | With measured model times |
|---|---:|---:|
| Instant command ("scroll down"), no model | 23 ms p50, 27 ms p95 | 24 ms p50, 33 ms p95 |
| Type into a field (element command) | 46 ms p50, 56 ms p95 | 1,232 ms p50, 1,408 ms p95 |
| Click a pixel (waits for the safety decision) | 45 ms p50, 49 ms p95 | 1,678 ms p50, 1,816 ms p95 |

The model adds its time to first token: 1.2 s median for Gemini 3.1 Flash Lite through OpenRouter in our live runs. A pixel click also waits for one safety decision, about 0.4 s median on the OpenAI Decisions API; typing one plain line into an ordinary text field is checked locally instead, in microseconds. These times exclude cloud transcription. Live mode (Gemini Live by default) hears, sees and answers in one session and is not in these numbers. Raw runs and the full tables: [BENCHMARKS.md](BENCHMARKS.md), "Push to talk".

Measured from the end of speech to feedback, the first action and the first answer: [BENCHMARKS.md](BENCHMARKS.md). The benchmark runs offline with no model or network (`make bench-speed`), and the page is rendered from the committed raw runs.

## Compass compared

<p align="center">
  <img src="assets/compass-feature-compare.png" alt="Compass compared with the two products in the table below on open source, models, platforms and price. Compass: MIT, any model, macOS, free apart from your model usage.">
</p>

| | Compass | OpenAI Skydive | HeyClicky |
|---|---|---|---|
| Open source | Yes, MIT | No | No (an old MIT snapshot exists) |
| Models | Any: OpenAI, Anthropic, Gemini, OpenRouter, local | OpenAI only | Chosen by the vendor |
| Platforms | macOS | macOS | macOS and Windows |
| Price | Free, you pay your model usage | ChatGPT Pro, from $100 a month | Free tier, $20 and $100 plans |

Details for other products as of December 2026.

## Command grammar

```
move X Y            click X Y [left|right|middle] [xN]     double X Y
drag X1 Y1 X2 Y2    scroll X Y DX DY                        type "text"
drag X1 Y1 X2 Y2 X3 Y3 ... [ms=N]   (press at the first point, pass through each next point, let go at the last; ms=N: the whole drag takes N ms)
move X Y ms=N       (the pointer glides there over N ms instead of jumping, 1 to 10000)
press KEY[+KEY]     hold KEY | release KEY                  wait MS
hold mouse [left|right|middle] | release mouse
inspect X Y W H     say "short spoken reply"                done "summary"
task add "..." | task activate ID | task done ID | note "..."
point "Click the \"Apply\" button"   (pointer lane, when configured)
press #N            type #N "text"      focus #N             (accessibility element N)
open "Safari"       open "Downloads"                        (open an app or a folder)
open "https://example.com"   open "mailto:hello@example.com"  (Mac app, web page or mail draft)
point X Y ["label"] | point #N ["label"]                     (Guide mode: show, never act)
circle X Y R        arrow X1 Y1 X2 Y2   highlight X Y W H    clear   (ink on the overlay)
```

The planner can also write these lines, which the brain handles itself. No client sees them as written:

```
confirm "why"       (you are asked before its next acting line runs)
keep NAME "text"    (a named note it sees in full every turn; the same NAME replaces it)
recall "text"       (search its earlier tasks and notes; the app allows it only while Memory is on)
shortcut NAME       (a macOS system shortcut by name, such as mission_control or show_desktop;
                     sent as press KEYS with the keys you set for it in System Settings > Keyboard >
                     Keyboard Shortcuts; one you turned off is refused; not in Background mode)
move X Y slow       (slow, normal or fast: the pointer glides there, for menus that close when it jumps)
move +DX -DY        (from where the pointer is now)
```

Each turn also tells the planner the date and time, how old its screenshot is, and, on a computer with more than one display, which display it sees. Three settings in `~/.config/compass/config.toml` shape this: `instructions` (your standing instructions for every request, such as "answer in French"; they never override the safety rules, and a project's own `compass.toml` cannot set them), `notes_per_turn` (how many notes it is shown, 5 by default) and `temperature` (sent to the model only when you set it).

**Instant commands.** These requests skip the model: the brain matches them first and sends the lines above through the same safety gate and mode.

| Say or type | Runs |
|---|---|
| scroll up / down [N], scroll down a bit | `scroll` at the pointer (push to talk) or the screen centre |
| next tab, previous tab | `press control+tab`, `press control+shift+tab` |
| zoom in, zoom out | `press cmd+=`, `press cmd+-` |
| press cmd+t, press return | `press ...` |
| click, double click, right click | at the pointer when you release the talk shortcut (⌃Space by default) |
| type hello, type "see you at 5, ok" | `type "..."` (quote text that reads like a task) |
| open Safari, open the Downloads folder | `open "..."`: Background opens without taking focus, Drive brings it forward, Dry-run only checks the name |
| open example.com, open github.com/trending | The Mac app adds `https://` to a bare domain with a real top-level domain and opens it in the default browser. One spoken full stop is dropped ("Open Amazon.com."); an app name such as "Open Notes." still opens the app. Private mode requires the shared browser. |
| open mailto:hello@example.com?subject=Hello%20there | Start a draft in the default mail app. Only `subject` and `body` are supported. Private mode refuses mail drafts. |
| again, a little more | repeats the last scroll (or half of it) within 15 seconds |

On macOS, `open` can use an app's localized display name even when the Mac uses a different language. After trying filenames and running apps, Compass checks names and bundle identifiers in the usual Applications folders. A translated name never wins over another app's filename, bundle identifier or Info.plist name. If several installed apps match at the same level, nothing opens: use the exact filename or the bundle identifier. In Private mode, `open` still opens only the shared app, whichever of its names you use.

Coordinates are screenshot pixels; the executor maps them to screen points. When the app limits itself to one target app, each turn also lists that app's accessibility elements as `#N`, and the model can act on an element by its number instead of guessing pixels. The app checks the element again right before acting and refuses if it changed.

For models that use a 0–1000 grid, Guide scales each point of a pen or marker stroke to the screenshot. It clips the bounds of boxes, highlights, ellipses and eraser marks to the frame. If both ends of a line or arrow land on one pixel, Guide rejects it.

## What leaves your computer

While Compass runs, it streams your screen to the model you pick, like other screen agents. The first time, one screen says so before any frame is sent: "Compass sends your screen, your voice and the text of the app you are using to <provider>, while it is running." You accept it once. While it is connected, the menu bar shows what goes where: "Screen → OpenAI" while it works for you, "Shared with OpenAI when you ask" while idle, and "OpenRouter (Google model)" when a router passes your request on.

| What | Whole screen (default) | Private mode (one app) |
|---|---|---|
| Screen frames | Every window on the display you use | That app's windows only, the rest black |
| Voice | While you hold the talk shortcut (⌃Space by default), or always while Live is on | Same |
| Accessibility text | The app being acted on; never password fields | That app only; never password fields |
| Selected text | What you have selected in the app you are using when you ask, up to 4,000 characters, including any part scrolled out of view; never from a password field | Selected text in that app only |

| Who gets it | What | How often |
|---|---|---|
| Your model (OpenRouter, OpenAI, Anthropic, Google, DeepSeek) | Newest frame, task, accessibility text, the text you had selected when you asked, your notes for the app in use | Once per planning turn |
| Live model (Google by default, or OpenAI) | Voice and screen | While Live is on: about 1 frame a second while you talk |
| Cloud transcription service (OpenAI by default, or DeepSeek when using its planner without an OpenAI key) | Push-to-talk audio | Per push to talk |
| OpenAI, if its key is saved | Reply text for optional spoken replies, and the action and frame for the safety check | Per spoken reply and per safety check |

A local planner keeps planning on your Mac. Cloud voice features send audio or reply text to their providers. Settings > Privacy switches between the whole screen and Private mode.

## Safety

Compass acts for you and stays out of your way, and you can always stop it:

- **Background by default in the app.** It acts in your apps while your pointer stays put. Dry-run (plans, posts nothing) and Drive (real mouse and keyboard, its own opt-in in Settings) are one click away. The command line stays dry-run unless you pass `--live` and confirm.
- **Asks only before what you cannot undo.** Sending a message or email, deleting, purchases and payments, and entering credentials ask first, and so do quitting an app and closing a window or tab. Settings > Safety turns these confirmations off; quitting an app and closing a window or tab still ask.
- **Esc twice stops everything.** Press it twice within one second; held keys are released. `--live` refuses to start if it cannot listen for this.
- **Your input wins.** In the app's Drive and Dry-run modes, moving the mouse or typing pauses the task until you have been still for 1.5 seconds, and stops it if you keep going for 20 seconds. In the CLI it pauses the same way. In Background mode you keep working in other apps while it acts, and Esc twice still stops it. With a gamepad, head pointer or other assistive pointer, set Settings > Safety > Pointer tolerance to Assistive: pointer drift no longer counts as taking over, while a deliberate move, a click or a key still does.
- **Passwords stay out.** Password and secure field values are never read or sent.
- **No telemetry.** Timing logs stay on your machine under `runs/`. Frames go only to the model providers you choose; use a local model if that is not acceptable.
- **MCP stays local.** HTTP binds to `127.0.0.1` and requires a bearer token. Anyone with the token can use the same brain and see screen images. Share it only with trusted clients.

Report vulnerabilities privately; see [SECURITY.md](SECURITY.md).

## FAQ

**Do I need an API key?** Not to try it: the Demo model is scripted and runs offline, and a local model through Ollama needs no key. For real work, one OpenRouter key gives you most models; OpenAI, Anthropic and Gemini keys work directly.

**Where do my keys go?** The app keeps them in your login Keychain and passes the ones the brain needs (your model's key, the Live model's key, and OpenAI's for voice) to the brain it starts, as environment variables of that one process. A brain you start yourself, and the command line, read your environment instead. Keys are never written to files or logs, and provider errors that echo a key back are scrubbed before they are shown or logged.

**My Ollama-compatible endpoint requires a Bearer key.** Set `OLLAMA_API_KEY` in the environment of the process that starts the brain, and the gateway's URL in the brain's config (`~/.config/compass/config.toml`):

```toml
[base_urls]
ollama = "http://127.0.0.1:12345/v1"
```

Replace the example URL with your gateway URL; for a gateway on another host, use HTTPS. The key goes only to that address, and `openai-compatible:<model>` keeps its own `OPENAI_COMPATIBLE_API_KEY`. To read the key from another variable, name it under `[keys]`, for example `ollama = "OPENAI_COMPATIBLE_API_KEY"`. The brain Compass.app starts gets only the keys saved in the app, which has no Ollama key field yet: use a brain you start yourself and turn off "Start the brain automatically" in Settings > Brain.

**What leaves my Mac?** Your whole screen while Compass runs (or one app's windows in Private mode), your voice while you hold the talk shortcut (⌃Space by default) or while Live is on, and the text of the app you are using, sent to the providers you picked. See [What leaves your computer](#what-leaves-your-computer). There is no telemetry. Pick a local model if nothing should leave the machine.

**Will it take over my mouse?** Only in Drive mode, which you have to allow in Settings. Dry-run posts nothing, and Background acts in your apps while your pointer stays put. Esc twice stops everything in every mode.

**What does `network (cache write failed)` mean in `compass models`?** The list is fresh, but Compass could not save it for offline use. Check that the `catalog` folder under your configured `data_dir` is writable, then retry with `--refresh`.

**Do I need Xcode?** No. The Command Line Tools build and test everything.

**The app says it cannot find its brain.** Run `make app` in the Compass folder (it records where the brain lives), then click Retry. `make doctor` explains anything else that is missing.

**Windows or Linux?** No. Compass is a Mac app. v0.4.0 was the last release with Windows and Linux preview builds.

<a id="intel-mac"></a>**Intel Mac?** Not supported, and not tested; Compass says so plainly instead of failing. `Compass-macOS.dmg` is built for Apple silicon only. A source install (`make app`) stops at the `cryptography` package: since version 49 it ships no ready-made wheel for Intel Macs, so pip builds it, which needs a Rust toolchain and OpenSSL 3 (macOS only has LibreSSL). Compass does not pin an older `cryptography` because those versions have known security advisories. To try anyway, at your own risk: install Rust with [rustup](https://rustup.rs) and OpenSSL 3 (for example Homebrew's `openssl@3` formula), then run `export OPENSSL_DIR="$(brew --prefix openssl@3)"` and `make app` (the [cryptography install docs](https://cryptography.io/en/latest/installation/#building-cryptography-on-macos) have the details). Other parts may still not work on an Intel Mac.

## Roadmap

- MCP server: more tools and remote brains.
- More providers and decision backends.
- Published latency benchmarks across models.

## Contributing

Pull requests are welcome. Tests run offline with no network and no real input. Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup and the rules that keep this safe to run on people's machines.

**How we review contributions.** Every change is reviewed by the maintainer before it lands. Since 15 December 2026, outside pull requests are not merged as they are: we port the change into our own tree with its tests, name the pull request in the commit and add its author as a co-author. Nothing lands unless `make ci` passes (every test offline, secret scan, dependency audit, workflow policy). The safety gate still asks before sends, deletes, purchases, payments and credentials, and no answer means no. Details in [CONTRIBUTING.md](CONTRIBUTING.md#how-we-review-contributions).

```bash
make test                     # Python tests, then Swift tests (CI runs the same on macOS)
```

## License

MIT. See [LICENSE](LICENSE).

The optional pointer lane talks to [Dexter-1 0.8B](https://huggingface.co/SteelmanLabs/Dexter-1-0.8B) by Steelman Labs, whose model and [server code](https://github.com/Steelman-Labs/dexter) are licensed under Apache 2.0. Neither is bundled; you run the server yourself.
