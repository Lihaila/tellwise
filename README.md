<p align="center">
  <a href="https://lihaila.com/en/tellwise"><img src="assets/tellwise-card.png" alt="Tellwise: talk to your Mac, it clicks. The free, open-source alternative to Skydive. Live voice chat, any AI model, 10 languages." width="760"></a>
</p>

<h1 align="center">Tellwise</h1>

<p align="center"><b>Talk to your Mac. It listens, watches and clicks.</b></p>

<p align="center">A free, open-source alternative to OpenAI's Skydive: live voice control of your Mac,<br>with the AI model you choose, in 10 languages. No subscription, no region lock.</p>

<p align="center">
  <a href="https://lihaila.com/en/tellwise"><b>Download for macOS</b></a> ·
  <a href="https://github.com/Lihaila/tellwise/releases/latest">Releases</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#try-it-in-60-seconds">Build from source</a>
</p>

<p align="center">
  <a href="https://github.com/Lihaila/tellwise/releases/latest"><img src="https://img.shields.io/github/v/release/Lihaila/tellwise" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-notarized-success" alt="Apple silicon, notarized">
</p>

## Quick start

1. **Download** the latest `Tellwise.dmg` from [lihaila.com](https://lihaila.com/en/tellwise) or [Releases](https://github.com/Lihaila/tellwise/releases/latest), drag Tellwise into Applications and open it. It is signed and notarized by Apple, and Python is bundled inside: nothing else to install. macOS 14 or later, Apple silicon.
2. **Allow** Microphone, Screen Recording and Accessibility. Setup walks you through each; reopen Tellwise after turning on Screen Recording.
3. **Pick a model** and paste its API key (kept in your login Keychain), or choose a model running on your Mac. *Demo* needs no key and never clicks anything.
4. **Talk.** Click the menu bar icon and turn on **Continuous voice**, then just speak. Prefer push to talk? Hold **Right ⌥**, speak, let go. You can also type.

Start in **Dry-run** to see where it would click, then switch to **Background** (works inside the app, your pointer stays put) or **Drive** (your real mouse and keyboard). Press **Esc twice** to stop at any time.

## What you can say

- "Open my downloads" · "Close the browser" · "Open Bluetooth settings"
- "Rename the Q4 deck in Finder to Q4 final"
- "Find the Kitehouse invoice in Mail"
- "打开微信" · 「Chromeを開いて」 · "크롬 닫아줘" · "Öffne die Systemeinstellungen"

Opening and quitting apps, folders, Settings panes and websites happens instantly, in any of the supported languages, without waiting on a model. Everything else is planned on a live view of your screen.

## Live voice, with any model

| Your model | Continuous voice |
|---|---|
| **Gemini Live** or **OpenAI Realtime** | A realtime session: it acts while you are still speaking, answers out loud, and you can cut in to change course. |
| **Any other provider**: Qwen, Anthropic, DeepSeek, Kimi, GLM, Doubao, OpenRouter or a local model | Hands-free: it keeps listening, acts each time you finish a request, and replies in an on-screen bubble. |

Either way there is no key to hold, and the same safety rules apply: dry-run, confirmation before sending, deleting or paying, and Esc twice.

> Tellwise is built on [Freefall](https://github.com/walidboulanouar/freefall) by Walid Boulanouar and the Freefall contributors (MIT).
> It adds a self-contained app build (Python brain embedded in `Tellwise.app`, no repo or venv needed), a DMG, and its own name and icon.
> The Python engine keeps its upstream name, `freefall`, so the CLI commands below are unchanged.

## Languages

The app UI is in English, 简体中文, 繁體中文, 日本語, 한국어, Español, Français, Deutsch, Português (Brasil), Русский and Italiano. It follows the macOS language, or the per-app language in System Settings > General > Language & Region. Strings live in `app/Resources/Localizations/<lang>.lproj/`; the keys are the English text. The model replies in the language of your request, spoken or typed.

## Voice

Turn on **Continuous voice** in the popover, or hold the talk key (**Right ⌥** by default; change it in Settings > Shortcuts), and speak in any language; the model answers in the language you used. Speech to text is picked for you:

- **Your provider's transcriber** when you have a key for one: Qwen (`qwen3-asr-flash`), OpenAI (`gpt-4o-mini-transcribe`), Gemini or GLM (`glm-asr-2512`). The planner's own vendor comes first; other models (Kimi, Doubao, DeepSeek, Anthropic) borrow any of these keys. These detect the language you speak.
- **Apple speech recognition** with a local model or no transcriber key: offline on the Mac when the language is installed for dictation, otherwise Apple's speech service (no key). *This Mac only* in Settings > Voice keeps it strictly offline. It needs the language up front: the Mac's language, or the one you pick in Settings > Voice.

## Standalone app (no Python setup)

```bash
app/scripts/bundle-standalone.sh   # -> app/build/standalone/Tellwise.app and Tellwise.dmg
```

This embeds a relocatable Python 3.12 and the pinned dependencies inside the app (about 130 MB, Apple silicon).
Set `FREEFALL_SIGN_ID="Developer ID Application: ..."` to sign it for distribution, then notarize with `xcrun notarytool`.

Tellwise is a voice and screen agent for macOS that works with any model: OpenAI, Anthropic, Google Gemini, OpenRouter or a model running on your own machine. It streams your screen and your voice, starts acting while you are still talking, and hands quick judgments to a fast decision model so the big model only plans.

## Try it in 60 seconds

You need macOS 14 or later, the Command Line Tools (`xcode-select --install`, no Xcode) and Python 3.11+ or [uv](https://docs.astral.sh/uv/).

```bash
git clone https://github.com/Lihaila/tellwise && cd tellwise
make app                      # Python brain in .venv + Tellwise.app, one command
open app/build/Tellwise.app
```

The app starts its own brain. Onboarding asks for three permissions, lets you pick a model and paste its key (saved in your login Keychain), then runs a **dry run**: Tellwise plans steps on your real screen and shows where it would act, and clicks nothing. No key yet? Pick **Demo**, a scripted model that needs no key and no network.

Terminal only, no app:

```bash
make demo                     # scripted dry run, no key needed
make doctor                   # what is missing, and how to fix it, in plain words
```

## How it works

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

- **Native macOS app.** A menu-bar app with push to talk (hold the talk key), an on-screen companion that shows where it is about to act, and three input modes: Dry-run, Background (works inside another app while your pointer stays put) and Drive. See [The macOS app](#the-macos-app).
- **Any model.** One `vendor:model` string picks the planner: OpenAI, Anthropic, Gemini, OpenRouter, Ollama, LM Studio, vLLM or any OpenAI-compatible server. No vendor SDKs; every adapter is a thin HTTP client.
- **Continuous screen.** ScreenCaptureKit capture that only sends changed frames, downscaled and timestamped. Retina and multi-display aware. Hide any app from capture with `--exclude-app <bundle id>`.
- **Voice in.** Live microphone or a WAV file. Partial transcripts are checked while you speak, and the agent starts as soon as the request is complete.
- **Commands run as they stream.** The planner writes one command per line (`click`, `type`, `press`, `drag`, `scroll`, ...) and each line runs the moment it is complete.
- **Fast decision model.** Bounded questions (is this speech for me, is the step done, is this action risky, is the plan stale) go to a typed decision backend: OpenAI Decisions, structured output from any provider, TypeSafe, or an offline heuristic.
- **Realtime and computer-use models.** OpenAI Realtime, Gemini Live and Gemini Computer Use are supported providers.
- **Live mode (preview).** An always-on voice and screen session: one realtime model hears you, watches the screen and acts through tools while you talk. See [Live mode](#live-mode-preview).
- **Six clocks.** Every action logs observation, transport, inference, dispatch, app response and feedback time to local JSONL. `freefall replay` prints the table; `freefall bench` measures capture and provider latency.
- **MCP server.** `freefall mcp` lets other agents (Claude Code, Codex, Cursor) watch the screen, start tasks and send commands through the same safety gate. See [Use it from other agents](#use-it-from-other-agents-mcp).
- **Brain server.** `freefall serve` runs the planner, decision model, safety gate and task list behind a local WebSocket. The macOS app streams frames and audio to it.
- **Safe by default.** Dry-run unless you pass `--live`. See [Safety](#safety).

## Command line

`make app` (or `make brain-only` to skip the app) puts the `freefall` command in `.venv`. To install by hand instead:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"            # add ,voice for the microphone: ".[dev,voice]"
```

Grant Screen Recording, Accessibility and Input Monitoring to the terminal you run it from, then check your setup. `doctor` shows permissions, which API keys it can see (names only, never values) and which models answer, then lists what to fix in plain words, with the exact System Settings page to open:

```bash
freefall doctor
```

Dry run on your real screen. It prints the commands and the OS events they would cause, and injects nothing:

```bash
export OPENROUTER_API_KEY=...       # and OPENAI_API_KEY for the decision model
freefall run --dry-run --text "search for Jev in the browser" \
  --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

When the dry run looks right, go live. Tellwise asks you to confirm first. Press **Esc twice** within one second to stop everything; touching the mouse or keyboard pauses the agent.

```bash
freefall run --live --text "search for Jev in the browser" \
  --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

Talk instead of typing:

```bash
freefall run --voice --provider gemini:gemini-3.1-flash-lite           # microphone
freefall run --voice-file hello.wav --provider gemini:gemini-3.1-flash-lite
freefall replay runs/                                                  # timing table of the last run
```

## Live mode (preview)

Live mode keeps one realtime multimodal model connected: it hears you continuously, sees the screen as it changes (about one frame per second while you talk, fewer when idle) and acts through tool calls while you are still speaking. It is separate from the `--live` flag, which only turns off dry-run.

- **Tools.** `act` runs command lines, `find` resolves a described target from the target app's accessibility tree first and falls back to a grounding model, `check` asks the decision model whether something is done, `say` shows text in the speech bubble, and `task` hands longer multi-step work to the regular planner.
- **Same safety.** Every action goes through the same gate as the rest of Tellwise: risk check, confirmation for sends and deletes, dry-run, Background and Drive modes, and Esc twice. Raw coordinates are only accepted near something `find` returned.
- **Privacy.** With a target app set, only that app is captured and read: accessibility lookups read the target app only, password field values are never read, and anything outside the target app's windows is masked out of the frames.
- **Providers.** `live_provider` in `freefall.toml`: `gemini-live:<model>` (default) or `openai-realtime:<model>`. `qwen:<model>` (Qwen Omni realtime) is experimental and untested: the CLI can use it, the app never offers it. `fake:fixture` runs offline for tests.

Turn it on with **Continuous voice** in the app's popover (with a provider that has no realtime model, the app runs the hands-free variant described in [Live voice, with any model](#live-voice-with-any-model)), or headless with `app/build/freefall-client connect --target-app FixtureApp --mode background --live`. `freefall bench live` compares Live mode with the planner loop on `FixtureApp`.

Live mode is a preview. Results with real models are still being measured, and the OpenAI Realtime backend has not been run against the live API yet.

## The macOS app

<p align="center">
  <img src="assets/tellwise-popover.png" alt="The Tellwise menu-bar popover: a field to ask Tellwise to do something, the Dry-run, Background and Drive mode switch, and a running task with its steps." width="300">
</p>
<p align="center">
  <img src="assets/tellwise-companion-states.png" alt="The Tellwise companion, a small speech bubble whose tail is the click point, in seven states: idle, listening, thinking, working, paused, error and done." width="760">
</p>

Tellwise for Mac is a menu-bar app in `app/` (Swift, macOS 14 or later). It captures the screen, streams it with your voice to the Tellwise brain, and runs the brain's commands. Build it with the Command Line Tools; Xcode is not needed.

```bash
make app                             # .venv brain + app/build/Tellwise.app, ad-hoc signed
make app-debug                       # same with a faster debug build
```

When nothing answers at the brain URL (`ws://127.0.0.1:8765/v1/session` by default), the app starts the brain from this folder's `.venv` (or with `uv run`) using the model you picked, and stops it when you quit. API keys you paste in onboarding or Settings are stored in your login Keychain and handed only to that brain process, never written to files. If something is missing, the popover says what to run. The brain's log is `~/Library/Logs/Tellwise/brain.log`.

To run the brain yourself (another port, a remote machine, your own keys from the environment), start it first and the app uses it as is, or turn off "Start the brain automatically" in Settings:

```bash
freefall serve --provider openrouter:anthropic/claude-haiku-5.5 --decider openai:gpt-6-luna
```

Hold the talk key (see Settings > Shortcuts) to talk, or type in the popover.

**Permissions.** Onboarding walks you through each one and opens the right System Settings page.

| Permission | Why |
|---|---|
| Screen Recording | frames for the model |
| Accessibility | pressing buttons, focusing fields and inserting text; posting input; noticing when you touch the mouse or keyboard |
| Microphone | open only while you hold the talk key or Continuous voice is on |
| Input Monitoring | only if macOS refuses the listen-only input tap without it |

**Three modes.** Pick one in the popover.

| Mode | What it does | Your pointer | When you touch the mouse or keyboard |
|---|---|---|---|
| Dry-run | Plans the input and shows the companion at the target. Posts nothing. | untouched | the current command stops |
| Background (app default) | Acts inside the target app through Accessibility (press, focus, insert text), else sends input to that app only. Another app can stay in front. | never moves | nothing: keep working in other apps |
| Drive | Uses the real mouse and keyboard, like a person. Needs "Allow Drive mode" in Settings. | moves | you take over: the command stops and held keys and buttons are released |

In every mode, **Esc twice** within one second stops everything. Actions that need your confirmation show a countdown pill with Cancel and Now:

The companion shows what Tellwise is doing at a glance:

Background mode is tested end to end against `FixtureApp`, a small test app in the package: Tellwise typed into its search field and pressed Search, the result label read back "Results for Jev" through Accessibility, and the frontmost app stayed the same.

For scripts and CI there is a headless client with the same stack and no UI:

```bash
app/build/freefall-client doctor           # permissions, displays, keyboard layout
app/build/freefall-client connect --brain ws://127.0.0.1:8765 --mode background --target-app FixtureApp
```

Swift tests run offline (no capture, no microphone, no posted input; one test starts the brain from `.venv` on a free local port when it exists):

```bash
cd app && ./scripts/test.sh                # use this rather than plain `swift test` with only the Command Line Tools
```

## Use it from other agents (MCP)

`freefall mcp` serves MCP over stdio. For HTTP, set `FREEFALL_MCP_TOKEN` to a random secret generated with `openssl rand -hex 32`, start `freefall mcp --http 127.0.0.1:8766`, and send `Authorization: Bearer <token>` on every request to `http://127.0.0.1:8766/mcp`. Put your provider keys in the environment the server starts in. If a client cannot find `freefall`, use the full path from `command -v freefall`.

Claude Code:

```bash
claude mcp add freefall -- freefall mcp
```

Codex (`~/.codex/config.toml`):

```toml
[mcp_servers.freefall]
command = "freefall"
args = ["mcp"]
```

Cursor (`.cursor/mcp.json`):

```json
{ "mcpServers": { "freefall": { "command": "freefall", "args": ["mcp"] } } }
```

Tools:

| Tool | What it does |
|---|---|
| `freefall_observe` | Latest screen frame plus label, mode and tasks |
| `freefall_run_task` | Start a task (`text`, `mode`, optional `provider` and `decider`); returns a task id |
| `freefall_task_status`, `freefall_tasks` | Follow one task or list them |
| `freefall_act` | Send command lines, validated and passed through the safety gate |
| `freefall_decide` | Ask the decision model typed questions about the current frame |
| `freefall_point` | Hand one mouse step (`Click the "Apply" button`) to the optional pointer lane |
| `freefall_stop` | Stop the planner and cancel pending commands |
| `freefall_set_mode` | Switch between `dry-run`, `background` and `drive` while idle |

Run `freefall serve` with the app connected and the MCP server drives the app through the same brain. With no app connected, it captures the screen itself and runs in dry-run only.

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
| `qwen:<model>` | Qwen on Alibaba Cloud Model Studio (阿里云百炼), e.g. `qwen:qwen-vl-max`; key `DASHSCOPE_API_KEY` |
| `kimi:<model>` | Kimi on Moonshot AI (月之暗面), e.g. `kimi:kimi-k2.6`; key `MOONSHOT_API_KEY` |
| `glm:<model>` | GLM on Zhipu AI (智谱), e.g. `glm:glm-4.6v`; key `ZHIPUAI_API_KEY` |
| `doubao:<model>` | Doubao on Volcengine Ark (火山方舟), e.g. `doubao:doubao-seed-2-0-lite-260215`; key `ARK_API_KEY` |
| `deepseek:<model>` | DeepSeek (深度求索), e.g. `deepseek:deepseek-flash` (image input since V4 Flash); key `DEEPSEEK_API_KEY` |
| `ollama:<model>`, `lmstudio:<model>`, `vllm:<model>`, `openai-compatible:<model>` | local or self-hosted servers |

The Chinese endpoints default to mainland China. Override one with `FREEFALL_<VENDOR>_BASE_URL`, for example `FREEFALL_QWEN_BASE_URL=https://dashscope-intl.aliyuncs.com/compatible-mode/v1` or `FREEFALL_KIMI_BASE_URL=https://api.moonshot.ai/v1`. The planner needs a model that accepts images, so pick a vision model ID, not a text-only one.

Decision models (`--decider`): `openai:gpt-6-luna` (OpenAI Decisions API), `structured:<provider string>` (JSON answers from any provider above), `jev` (TypeSafe), `local` (offline heuristics, used when no key is set).

Keys are read from environment variables (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, ...) at call time and never written to disk. Use another variable name with `--key-env anthropic=MY_CLAUDE_KEY`. See `.env.example`.

Pointer lane (optional): with `FREEFALL_POINTER=dexter` and `FREEFALL_DEXTER_URL=ws://host:port/ws` pointing at a running Dexter-1 server, the planner can write `point "Click the \"Apply\" button"` and a small pointer model finds the target. The clicks, scrolls and drags it returns go through the same safety gate and modes. It only sees frames of the one app the client targets. On an M1 Pro (MLX) a step takes about 0.95 s; a 4090-class GPU is built for about 0.13 s. `freefall doctor` checks the connection. The instruction text and the app's frames go to that server: for a remote one use `wss://` or an SSH tunnel and set `DEXTER_SERVER_KEY` (server) and `FREEFALL_DEXTER_KEY` (Tellwise); `ws://` to another host is refused unless `FREEFALL_DEXTER_ALLOW_CLEARTEXT=1`.

## Why it feels fast

- **Continuous screen, not screenshot turns.** Frames stream in as the screen changes, so the planner always sees a recent picture without waiting for a capture step.
- **Commands dispatched line by line.** The first click runs while the model is still writing the second line.
- **Quick judgments on a decision model.** Yes/no and pick-one questions go to a model built for them instead of the planner. On one screenshot, five typed judgments took 736 ms on the OpenAI Decisions API versus 2,619 ms to first text on the Responses API (single run, not a benchmark).
- **Risk checks overlap with streaming.** Each command is assessed as soon as its line arrives, so safety does not wait for the whole reply.


## Command grammar

```
move X Y            click X Y [left|right|middle] [xN]     double X Y
drag X1 Y1 X2 Y2    scroll X Y DX DY                        type "text"
press KEY[+KEY]     hold KEY | release KEY                  wait MS
hold mouse [left|right|middle] | release mouse
inspect X Y W H     say "short spoken reply"                done "summary"
task add "..." | task activate ID | task done ID | note "..."
point "Click the \"Apply\" button"   (pointer lane, when configured)
```

Coordinates are screenshot pixels; the executor maps them to screen points.

## Safety

Tellwise can see your screen and, in live mode, use your mouse and keyboard. It is built so you stay in charge:

- **Dry-run is the CLI default.** Nothing is injected unless you pass `--live` and confirm. In the app you pick the mode, and Drive mode needs its own opt-in in Settings.
- **Esc twice stops everything.** Press it twice within one second; held keys are released. `--live` refuses to start if it cannot listen for this.
- **Your input wins.** In the CLI and in the app's Drive and Dry-run modes, moving the mouse or typing stops the agent. In Background mode you keep working in other apps while it acts, and Esc twice still stops it.
- **Confirmation before irreversible actions.** Sending, deleting, buying and similar actions need your confirmation in live mode.
- **No telemetry.** Timing logs stay on your machine under `runs/`. Screenshots go only to the model providers you choose; use a local model if that is not acceptable.
- **MCP stays local.** HTTP binds to `127.0.0.1` and requires a bearer token. Anyone with the token can use the same brain and see screen images. Share it only with trusted clients.

Report vulnerabilities privately; see [SECURITY.md](SECURITY.md).

## FAQ

**Do I need an API key?** Not to try it: the Demo model is scripted and runs offline, and a local model through Ollama needs no key. For real work, one OpenRouter key gives you most models; OpenAI, Anthropic and Gemini keys work directly.

**Where do my keys go?** The app keeps them in your login Keychain and passes them to the brain it starts, as environment variables of that one process. The command line reads them from your environment. They are never written to files or logs.

**What leaves my Mac?** Screen frames, and your voice while you hold the talk key or Continuous voice is on, go to the model provider you picked and nowhere else. There is no telemetry. Pick a local model if nothing should leave the machine.

**Will it take over my mouse?** Only in Drive mode, which you have to allow in Settings. Dry-run posts nothing, and Background acts inside the target app while your pointer stays put. Esc twice stops everything in every mode.

**Do I need Xcode?** No. The Command Line Tools build and test everything.

**The app says it cannot find its brain.** Run `make app` in the Tellwise folder (it records where the brain lives), then click Retry. `make doctor` explains anything else that is missing.

**Windows or Linux?** Not yet. Tellwise is macOS 14 or later.

## Roadmap

- Signed and notarized app downloads, so you do not need to build the app yourself.
- MCP server: more tools and remote brains.
- More providers and decision backends.
- Published latency benchmarks across models.

## Contributing

Pull requests are welcome. Tests run offline with no network and no real input. Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup and the rules that keep this safe to run on people's machines.

```bash
make test                     # Python tests, then Swift tests (CI runs the same on macOS)
```

## License

MIT. See [LICENSE](LICENSE). Tellwise is a derivative of [Freefall](https://github.com/walidboulanouar/freefall), Copyright (c) 2026 Freefall contributors; the original copyright and license notice are kept in LICENSE. The standalone build bundles CPython (PSF license) and the Python packages listed in `pyproject.toml`, each under its own license.
