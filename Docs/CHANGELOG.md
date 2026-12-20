# Changelog

## Unreleased
- **Per-chat notes (`notes` tool).** A small scratch pad (1500 characters) for one chat. The model writes facts it must not lose (decisions, paths, versions, what worked, what failed) with `notes` (add / replace / clear / read); the notes are put back into the system prompt on every turn, so they survive when the token saver trims old messages. They belong to the chat: a new chat starts empty and deleting a chat deletes its notes. When the pad is full the model must shorten it. The prompt labels them as facts the model wrote, never as orders. Settings > Tools > Chat Notes switches it off. The chat screen now passes its own conversation id to the agent loop, because the first run of a brand-new chat has no stored id yet.
- **Sandbox switches in Settings.** Settings > Agent Guardrails > "Command sandbox": a switch for the whole kernel sandbox, and one each for blocking the network, limiting writes to the workspace, hiding private data in /var/mobile, blocking Mach services and blocking process takeover (the last four stay on by default). Turning a rule off removes only that rule from the profile; the sandbox self-test and the workspace-too-broad check only apply to the rules that need them; with every rule off the sandbox counts as off. `rm` is only offered while writes are confined, so switching that rule off also turns `rm` off.
- **`readWebPage` tool.** Reads an http(s) page as plain text: title, headings, paragraphs, lists, code blocks (indentation kept) and a numbered list of the links in the part returned, so the model can follow a "Download" link instead of guessing URLs. Menus and footers are skipped when the page marks its `<main>` content. Long pages come in parts with `offset`. Same address checks, redirect vetting, TLS and size limit as downloadFile; nothing is saved; JSON and plain text come back as they are; binary files are refused with a pointer to downloadFile; no JavaScript is run. The text is labelled as untrusted data. Switch: Settings > Tools > Read Web Pages. Replaces the idea of a command-line browser: nothing extra to install.
- **Ported from Crush (ideas only, our own code): six new agent features.**
  - `editFile` falls back to a whitespace-tolerant match when old_text is not found byte for byte (wrong indentation, tabs vs spaces, extra spaces): whole lines only, new_text is re-indented to the file, and the result says what was done.
  - **Project instructions:** an `AGENTS.md` (or `CLAUDE.md` / `CRUSH.md`) in the workspace root is added to the system prompt (6000 characters, root only, never through a symlink out of the workspace). Off with the default `agent_project_context` = NO.
  - **`todos` tool:** a task list the model keeps up to date; the current list is put back into the system prompt so the plan survives long chats.
  - **`listDirectory`, `findFiles`, `searchText` tools:** native, capped and fast, replacing ls / find / grep through the shell runner (no pipes there). They skip hidden files and build folders, never follow symlinks, binary files are skipped, and they stop after a few seconds on huge folders.
  - **Background jobs:** a command that runs longer than the command timeout is moved to the background instead of killed. New `background` flag on `runShellCommand`, new `jobs` tool (list / output / kill), a one-line note on the next tool result when a job finishes, at most 4 running jobs, hard limit per job 30 minutes (`agent_job_max_seconds`). Switch in Settings > Agent > Limits ("Slow commands to background"); off keeps the old kill-at-timeout behaviour.
  - **`askUser` tool:** the model can ask a question (with optional numbered choices). The question is shown in the chat, the run ends, and your next message is the answer.
- **Skills: built-in how-to guides the model loads on demand.** New `loadSkill` tool (Settings > Tools > Skills). Guides live inside the app (`Resources/Skills/<name>.md`, installed as `Agentic.app/Skills/`), not in the workspace, so the model cannot edit them. Only each skill's one-line description is sent with every request; the full guide costs tokens only when loaded. Placeholders such as `{{THEOS}}`, `{{SDK}}` and `{{TOOLS}}` are filled in from the real device when a skill is loaded. Replaces the always-on environment briefing. Shipped skills: `theos` (build apps, tweaks and tools), `reverse-engineering` (otool, nm, class-dump, ldid and the disassemble tool) and `finding-sources` (exact PyPI, GitHub, npm, crates and Apple open-source URLs for downloadFile, so the model does not hunt with web search).
- **Built-in disassembler (`disassemble` tool).** Capstone (ARM, Thumb, ARM64) linked statically into the app, so nothing has to be installed on the device and `cstool` is NOT in the default allowed binaries. Reads thin and fat Mach-O files (segments, symbol table, Thumb flags), accepts a symbol or an address, names branch targets, and handles raw files. Optional at build time: run `sh Tools/build-capstone.sh` once to fill `Vendor/capstone`; without the library the app builds as before and the tool does not exist. Adds about 1.5 MB to the app.
- **Multi-line input box.** Pasted text keeps its line breaks. The box grows up to 5 lines; the native rounded-rect look is unchanged.
- **Command guardrails:** fixes for glob patterns, `patch` and `sed -i` write targets, and path-jail edge cases.
- **No more silent hangs:** a command whose child never starts is killed after 15 s with a clear message, and a process that survives SIGKILL no longer blocks the tool call forever.
- Test script: the loop suite was missing `AGUsageTracker.m`; fixed.
- **Web search runs through Python 3 when it is installed** (`Resources/ddg_search.py`, same requests as `ddg_probe.py`). DuckDuckGo answered the bundled libcurl/OpenSSL 1.0.2 with its bot challenge (HTTP 202) after a few searches while a Python 3 build on the same phone kept working. Falls back to libcurl if `python3` is not found (defaults: `ag_search_via_python` = NO turns it off, `ag_search_python` = path to a specific python3). Failed searches now report the HTTP status and the start of the page text, and a block clears the saved search cookies.
- **Settings regrouped, one Tools & Permissions screen, ready-to-use defaults.** The main Settings list now holds
  only everyday items; Guardrails & Workspace, Chat History Limits and the Raw JSON Chat Debugger moved under one
  **Advanced** cell (new `AGAdvancedSettingsViewController`). *Tools* became **Tools & Permissions**: all tool
  switches plus the three "ask me before" switches (make/python, deleting files, downloading/cloning; the first
  two used to live in Guardrails, the third at the bottom of Tools). New master switch **Disable all prompts**
  (`agent_disable_all_prompts`, default off) with a confirmation warning; while it is on the three prompts answer
  NO and their switches are greyed out, and the saved choices return when it is switched off.
  New-user defaults: the three internet tools are now ON (downloads and clones still ask first); the default
  allowed binaries gained ar, ranlib, clang++, nm, otool, size, strings, plutil, sw_vers, pwd, cut, tr, tac, rev, nl,
  fold, paste, join, comm, cmp, seq, jq, od, hexdump, xxd, file, du, df, which, realpath, readlink, sleep, md5/sha
  checksums and chmod (path-checked like mv/touch). `clang++` gets the same plugin/wrapper checks as `clang`.
  Existing users keep whatever they saved. Tests updated and extended (`AgentToolsTests`, `ApprovalTests`,
  `ShellGuardrailsTests`).
- **Internet tools and Settings > Tools.** New tools the model can use: `webSearch` (DuckDuckGo, no key; its html and lite pages are used as fallbacks for each other, with browser-like requests, spacing, a 5-minute cache and a pause after blocks),
  `downloadFile` (http/https into the workspace, 100 MB limit, redirects re-checked) and `gitClone` (a snapshot of a
  public GitHub repository: the tar.gz archive is unpacked in-process with the bundled libcurl and zlib; there is no
  `.git` folder and no git binary is needed). Settings > Agent > **Tools** lists every tool with a switch. A tool
  that is off is left out of the declarations (the model is never told it exists) and the dispatcher refuses it as an
  unknown tool; with all off no tools block is sent at all. The five workspace tools stay ON by default, the three
  internet tools are OFF until you switch them on. "Ask before downloading" (default on) shows the usual approval
  prompt before `downloadFile` / `gitClone` write anything. Local and private network addresses are refused (also
  after a redirect), search results are labelled as untrusted text, symlinks and `.git` entries in archives are
  skipped. New defaults: `ag_tool_<name>`, `agent_confirm_network`, `ag_download_max_mb`, and the advanced
  `ag_allow_private_network` (allows LAN addresses, e.g. a server on your own network). New files:
  `AGToolSettings`, `AGNetworkTools`, `AGToolsViewController`; `AGHTTPClient` gained a streaming download. Tests:
  `Tests/NetworkToolsTests.m` plus new cases in `AgentToolsTests.m`.
- **Settings tidy-up.** The main Settings list is regrouped into Model, Agent, Chat, Token usage, Other devices and
  Advanced (it was Model / Mode / Agent & Debugging / Other devices). The paragraphs under the rows are gone: each row
  that needs an explanation has a small (i) button after its title that opens it in an alert. Agent Guardrails shows
  its number settings as labelled rows (Request gap, Command timeout, Max steps) instead of unlabelled boxes, and
  Chat History Limits is one section with three labelled rows. New `AGInfoCell` (Sources/UI) provides the (i) button.
- **Kernel sandbox for commands (Seatbelt).** Every command runs with writes limited to the workspace, no reads
  of `/var/mobile` outside the workspace/Theos, no network and no Mach lookups; descriptors above 2 are closed.
  The app first proves the kernel enforces the profile. `rm` is now on the default allowed list, behind the
  confirmation prompt, and only works while the sandbox is active (it refuses the workspace itself and its
  parents). If you saved your own Allowed Binaries list, add `rm` there. New `agent_sandbox*` defaults and
  `Tools/sandbox-probe` (device check). Not covered: signals/ptrace between your own processes and exec policy
  (the kernel ignores those rules). See Docs/SECURITY.md.
- **Web Access.** Settings > Other devices > Web Access starts a small HTTP server (port 8080 by default) that serves
  a responsive chat page (`Resources/agentic-web.html`, one file, no external resources) to any browser on the
  same network: phone, tablet, laptop, Android TV (D-pad friendly, dark/light, 17-20 px text on big screens).
  - **No password, the phone decides.** A device taps Connect, the phone shows "Allow web access?" with the
    device name, its address and a 4-digit code that the page shows too. Allow gives that browser a random token
    (kept in the browser, sent as `X-AG-Token`); Deny refuses. Questions expire after 2 minutes; at most 4 wait at
    once; one address can ask once every 2 s, a refusal blocks it for 30 s and three refusals for 10 minutes.
    Allowed devices are listed in Settings (swipe to remove, "Disconnect all"); unused for 30 days = asks again.
  - **One transcript.** The page and the phone show the same chat: a message sent from the web appears on the
    phone and the other way round; the chat list, new chat, open chat and Stop work from the page. Agent Mode is
    followed, not switched, from the page: it shows an Agent/Chat badge.
  - **Prompts stay on the phone.** The page cannot answer approval questions (`make`, `python`, deleting files)
    and has no endpoint for settings, keys or guardrails. While one waits, the page only says "Waiting for your
    approval on the phone: <title>"; the command and file contents are never sent to it.
  - **Host header allow-list** (DNS rebinding): only IP addresses, `localhost`, `*.local` and names in the
    `agent_web_allowed_hosts` default are answered; anything else gets 403.
  - Host suite `WebAccessTests.m` (84 checks, real sockets on localhost): request parsing limits, pairing rules,
    API auth, cross-site refusal, long polling, approvals never exposed.
- **`deleteFile` tool.** Moves a file or folder to `<workspace>/.agent-trash/<timestamp>/` (log in `log.txt`,
  restore with `mv`); nothing is ever deleted for good. Refuses the workspace, the Theos folder and their
  parents, Theos read-only dirs, `.git` and the trash; a symlink is moved itself and its target is never
  touched; folders need `recursive=true`. (`rm` is allowed only inside the kernel sandbox, see above.)
- **Confirmation prompts** for `make`, `python`, `python3` (`python` and `python3` are new on the default allowed list; if you saved your own Allowed Binaries list, add them there: the list is sent to the model in the `runShellCommand` description, and the prompt applies whatever the list says) and for deletes:
  Deny / Allow once / Allow for this task (forgotten when the next task starts or Stop is tapped). The prompt
  shows the command, the folder and the first lines of the script or Makefile. No answer in 10 minutes = denied;
  with no approval screen installed everything gated is denied. Switches: Settings > Agent Guardrails > Ask me before.
- **Background running.** `Info.plist` asks for the private modes `continuous` and `unboundedTaskCompletion`
  (jailbroken iOS honours them). While a task runs a background task assertion is held, and a local notification
  says when it finished. No audio is played. The debug log records `backgroundTimeRemaining` when the app goes to
  the background ("unlimited" = the plist modes are in effect).
- **Questions over other apps.** When the app is not visible, an approval question is shown as a system dialog
  (CFUserNotification, drawn by SpringBoard; Deny is the default button) so you can answer from anywhere, also on
  the lock screen; the agent thread waits for the tap. If iOS dismisses it early it is shown again (3 times), and if
  the system dialog is unavailable a local notification is posted instead and the question waits in the app.
  Coming back to the app swaps the dialog for the in-app alert. Switches and a "Test the approval dialog" row:
  Settings > Agent Guardrails > Background.
- New host suite `ApprovalTests.m` (prompt/deny/allow/timeout/Stop, and 40+ delete cases including the attacks).
  The UIKit parts are not covered by host tests and were only syntax-checked against stubs.
- **Thinking level setting** (Settings > Model > Thinking): Auto, Model default, Minimal, Low, Medium, High.
  Auto sends Medium to Gemini 3+ Flash-Lite models (at their minimal default they end multi-step agent tasks
  too early) and nothing to other models. thinkingLevel is only sent to Gemini 3 and newer (2.5 answers HTTP 400,
  so there it is skipped) and never together with the hidden `ag_thinking_budget`. Only used in Agent Mode.

## 1.2.0
- **OpenAI-compatible endpoints** next to Google Gemini. *Settings > Model Configurations* now has two sections,
  "Google Gemini" (as before) and "OpenAI Compatible" (OpenAI, OpenRouter, DeepSeek, Groq, LM Studio, Ollama...),
  each with its own "Add..." row. Chat, Agent mode, the four tools, Token Saver, history, retry/backoff, step limit
  and the loop guard are shared; only the request/response format differs:
  `POST {base URL}/chat/completions`, `Authorization: Bearer <key>`, `tool_calls` / `tool` messages with matching
  `tool_call_id`s. The base URL may be `https://host/v1`, `https://host`, or a full `.../chat/completions`.
- Profiles saved by older versions have no type and stay Gemini; nothing to migrate.
- Chats can be continued after switching provider (call ids are matched by position). Caveat: continuing a chat
  that already used tools on an OpenAI-compatible model with a Gemini 3 model may be refused by Gemini, which wants
  its own thought signatures on earlier calls. Start a new chat in that case.
- Token usage row works for both (OpenAI `usage`, including cached tokens where the server reports them).
- Renamed `AGGeminiClient` to `AGChatClient` (it now speaks both APIs).
- Tests: strict fake OpenAI server (rejects bad auth, upper-case schema types, unmatched `tool_call_id`s with HTTP 400),
  OpenAI payload structure tests, loop tests for tool calls, pure chat and error bodies, all under zombie detection.

## 1.1.3
- **Pre-Execution Commands now expand `$NAME` and `${NAME}`** (not in single quotes), as a shell would.
  Since 1.1.0 commands run without a shell, so `export PATH=$PATH:/var/mobile/theos/bin` set PATH to the
  literal text `$PATH:/var/mobile/theos/bin`; `make` then could not find `sh`, `clang`, `ldid` and the like.
  Nothing is executed during expansion (no `$(...)`, no backticks).

## 1.1.2
- **Crash fix: the app died (SIGSEGV in the agent loop) as soon as the agent ran a second tool call.**
  Cause (introduced in 1.1.0): the loop guard kept an autoreleased string across iterations, but each
  iteration runs in its own `@autoreleasepool`, so the next iteration messaged freed memory. The guard now
  keeps plain numbers. The crash logs from three different builds all showed the same frame.
- New integration test runs the real agent loop against a fake Gemini server under `NSZombieEnabled`
  (which turns "message sent to a freed object" into a visible failure); all other suites run under it too.
  It also covers the stuck-model guard (stops after 3 identical calls) and the step limit.
- The 1.1.1 rendering changes were a wrong guess at this crash. They are harmless and kept (the text
  cleaner also saves tokens), but they were not the cause.

## 1.1.1
- **Crash fix (iOS 6.1.3 report: main thread inside UITextView layout while appending a message).**
  The new message styling is reduced to what the original code already used on iOS 6:
  - removed paragraph/line spacing attributes (not proven in the iOS 6 text view);
  - Courier is used only when the text is pure ASCII (otherwise the system font), so the text
    view never has to substitute fonts glyph by glyph; the `->`/`...` markers in monospaced
    blocks are ASCII instead of arrow/ellipsis characters;
  - tool output and all displayed text go through `AGTextUtil`: ANSI escape codes, NUL and
    other control characters (including the C1 range that Latin-1 decoding of binary output
    produces) and carriage returns are removed. This also stops them costing tokens.
- Host tests are now repeatable (they no longer inherit saved defaults from a previous run).

## 1.1.0

### Security
- Shell commands no longer run through `/bin/sh` (tokenizer + `fork/execve`). Closed: `$HOME`/`$()`/backtick
  expansion, `>file` redirects, newline-separated commands, `awk system()`, `sed e/w/r`, `find -exec`.
- Symlink-aware, boundary-safe path jail for every tool (old check was `hasPrefix` on a string:
  sibling directories like `SandBox-evil` and symlinks inside the workspace escaped it).
- **TLS certificate verification was disabled** (`CURLOPT_SSL_VERIFYPEER = 0`): anyone on the network
  could read the API key or inject tool calls. Now verified against the bundled Mozilla CA list.
- Request timeout was never applied (a stalled connection hung the agent forever); redirects are no
  longer followed with the API key header attached.
- `cycript` removed from the default whitelist; Theos `bin/makefiles/vendor/templates/sdks` are read-only.
- Settings screen defaults no longer silently replace the real whitelist/blocklists with shorter copies.
- Crash handler no longer loops forever on SIGSEGV and no longer logs to world-readable `/tmp`.

### Correctness
- Commands with empty output were **executed twice** (e.g. `mkdir`, `cp`, `mv`, `touch`). Fixed.
- `readFile` claimed "lines 1-200" but silently truncated after ~4000 characters, so the model skipped
  code. Output is now cut on a line boundary and the header says exactly which lines were shown.
- Tool output keeps its head **and tail** (the error is usually at the end of `make` output), exit codes are reported.
- Stop no longer leaves the conversation permanently broken (an unanswered function call made every later
  request fail with HTTP 400); histories are repaired before sending.
- Stop followed by a new message could revive the old agent loop (two agents in one chat). Runs are now
  identified by a counter; switching chats stops the running agent.
- Transient 429/5xx/timeouts are retried with backoff instead of ending a long task.
- Maximum steps per task and a repeated-call detector stop runaway loops.
- `thinkingLevel: HIGH` was sent on every agent request: rejected by Gemini 2.5 models and maximum
  reasoning cost on Gemini 3. Now off unless you opt in (`ag_thinking_level` / `ag_thinking_budget`).
- Provider profiles: two profiles with the same name+URL collided and renaming the active profile
  orphaned it. Fixed with stable ids (existing duplicates are repaired on first launch).
- Chat saves could finish out of order and leave an older snapshot on disk; `createdAt` was reset on every save.
- Error notices were sent back to the model as if it had said them; they are now local-only.

### Token usage
- `editFile` tool (exact-match replace): changing one line no longer means re-sending the file.
- Tool calls were sent twice (real call + display text). Fixed.
- **Token Saver** (on by default): when the estimated history passes a budget (default 24,000 tokens), old
  tool output and file contents inside old calls are shrunk, then old turns are dropped (the first message
  is always kept). It happens in steps and is remembered, so the request prefix stays identical between
  steps and Gemini's implicit caching can apply. Your saved chat is never changed.
  The old "auto-compress" asked the model to summarise the chat on every save and overwrote the history; removed.
- Settings shows the last request's prompt/cached/output token counts.

### Interface
- Appending a message no longer copies and re-measures the whole log (O(1) instead of O(chat)).
- Per-message render cache; regexes compiled once; correct markdown (code blocks untouched by bold/italic).
- Colored role labels, monospaced tool output, spacing. Terminal theme unchanged.
- Chat list uses an index file instead of parsing every chat.

### Structure
- One `AG` class prefix (the `CG` prefix collided with CoreGraphics), sources grouped by role,
  vendored libraries moved to `Vendor/`, dead Xcode project and unused classes removed
  (all recoverable from git history).

## 1.0.0 and earlier
First Theos build of the Gemini agent (fork of Legacy-Chatbox / ChatGPT for Legacy iOS).
