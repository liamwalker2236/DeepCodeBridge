<p align="center"><img src="assets/icon.svg" width="88" height="88" alt="DeepCodeBridge icon"></p>

# DeepCodeBridge

DeepCodeBridge is a native macOS menu-bar app that puts one local API in front of **DeepAI Code** and wires that API into Claude Code, OpenCode, Codex CLI, Aider, and MCP-enabled editor agents.

It is a protocol bridge, not a model: the app translates OpenAI Chat Completions, OpenAI Responses, and Anthropic Messages requests into the upstream DeepAI Code protocol, authenticates with your local DeepAI session, and keeps every coding CLI pointed at `127.0.0.1`.

![DeepCodeBridge dashboard showing the running loopback bridge, detected DeepAI session, and model routing presets](assets/dashboard.png)

## Highlights

- **One endpoint, three protocols** — OpenAI Chat, OpenAI Responses, and Anthropic Messages, including streaming SSE and tool calls.
- **Automatic client setup** — detect, install, update, configure, and verify Claude Code, OpenCode, Codex CLI, and Aider from one screen.
- **Engine Auto-Bridge** — notices an open Unity, Unreal Engine, or Godot project, installs the editor-side MCP bridge, updates project and global MCP configs, and can launch a ready-to-code terminal session.
- **Intelligence-preserving proxy** — native reasoning controls pass through untouched, older context is summarized near 175 KB instead of blindly truncated, and 429/502/503 failures retry with backoff while stalled streams fail over for that turn.
- **Model routing presets** — *Unmetered Max Intelligence*, *Dual-Speed Hybrid*, or *Custom Mapping*, backed by explicit global and per-CLI overrides.
- **Embedded Studio** — a real SwiftTerm PTY next to the proxy budget, token estimator, model switcher, engine status, and reversible Git checkpoints.
- **Trusted MCP discovery** — search the Official MCP Registry, enrich results with cached GitHub trust signals, inspect the exact launch command, and dry-run `tools/list` before installing into Claude Code, OpenCode, or Codex.
- **Agent skills** — install four curated, reviewable `SKILL.md` workflows into Claude Code and OpenCode, or create a project-specific skill from inside the app.
- **Command firewall** — generate and verify Claude Code `PreToolUse`/`PostToolUse` hooks and an OpenCode plugin with `tool.execute.before`/`after` handlers. Destructive commands are blocked and completed Bash commands are audited.
- **OpenCode 2 runtime** — inspect the v2 `cli.json`, start or restart the background daemon, and see native Code Mode status without rewriting unrelated settings.
- **Local by design** — Network.framework listener bound only to loopback, no CORS, credentials read from the local DeepAI session or the macOS Keychain. Onboarding uses masked keys and an IOKit hardware fingerprint, never a raw token or hardware UUID.
- **Native SwiftUI** — `@Observable` app state, a `MenuBarExtra`, a dark matte dashboard, live traffic inspector, and payload gauge.

## Requirements

- macOS 15 or newer
- Swift 6.0 or newer / Xcode 16 or newer to build
- An active DeepAI Code desktop session, or a DeepAI API key
- Node.js/npm for `npx`-based MCP servers and for CLI installations
- OpenCode 2.0 or newer for `cli.json`, the background daemon, and native Code Mode

The checked-in app was built on macOS with Swift 6.4 and Xcode 27. The package itself declares `.macOS(.v15)`.

## Build and run

```bash
swift build
swift test
./Scripts/build-app.sh
open DeepCodeBridge.app
```

`Scripts/build-app.sh` creates a release binary, assembles `DeepCodeBridge.app`, copies `Resources/Info.plist` and the app icon, and ad-hoc signs the bundle. The app can also be run directly from Xcode.

Tests cover JSON/SSE handling, translation, routing, stall detection, smart tool-catalog compaction, a real stdio MCP handshake and `tools/list` inventory, registry command/trust mapping, credential masking and onboarding states, generated shell and OpenCode before/after safety hooks, OpenCode 2 `cli.json` handling, project context generation, Git checkpoint rollback, config writers, backups, engine detection, project-file patches, terminal quoting, and settings persistence.

## First launch

1. Open **Settings → DeepAI session**. DeepCodeBridge searches for credentials automatically and shows one of three onboarding cards: auto-detected, manual fallback, or not found.
2. If auto-detection fails, click **Re-detect**, or paste an API key. The manual key is stored in the macOS Keychain (`com.deepcodebridge.credentials`), not in user defaults. The card only shows a masked key and its last four characters.
3. Leave **Start the bridge when DeepCodeBridge opens** enabled. The default listener is `http://127.0.0.1:8787`.
4. Open the **CLIs** tab, install anything missing, and click **Configure** for the clients you use.
5. Open **Skills** to install agent workflows and **Settings → Command firewall** to protect shell execution.
6. Open the **Inspector** while you work to see source detection, requested and routed models, sanitized parameters, latency, streaming state, and payload size.

### Credential sources

Auto-detection checks, in order:

- the app's Keychain item
- `~/.deepai-code/userdata/secrets/deepai-account.bin` and `.json`
- `~/.deepai-code/userdata/deepai/pi/deepai/auth.json` and `~/.deepai-code/userdata/deepai/dsh/auth.json`
- Application Support variants of the DeepAI Code account file
- `DEEPAI_API_KEY` and related environment variables
- common DeepAI Code Keychain service names

Only a valid-looking key is accepted. The app never logs or displays the full key. Hardware identity comes from IOKit's `IOPlatformUUID`; the raw UUID is hashed before it leaves the app and only the hash prefix is shown in diagnostics.

## API

The bridge accepts these routes on the configured loopback port:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/`, `/health` | Health and bridge status |
| `GET` | `/v1/models`, `/models` | Model catalog |
| `GET` | `/v1/models/{id}` | One model |
| `POST` | `/v1/chat/completions` | OpenAI Chat Completions |
| `POST` | `/v1/responses` | OpenAI Responses API |
| `POST` | `/v1/messages` | Anthropic Messages |
| `POST` | `/v1/messages/count_tokens` | Anthropic token counting |

Each POST route also works without the `/v1` prefix. The server speaks HTTP/1.1 with chunked streaming; it does not terminate TLS because it is loopback-only.

### Client base URLs

- Claude Code: `ANTHROPIC_BASE_URL=http://127.0.0.1:8787` (no `/v1`; Claude appends `/v1/messages`)
- OpenCode: `http://127.0.0.1:8787/v1` with the OpenAI-compatible provider
- Codex CLI: `http://127.0.0.1:8787/v1` with `wire_api = "chat"` (or `"responses"`)
- Aider: `http://127.0.0.1:8787/v1`

Claude is configured with the placeholder key `deepcode-bridge`; the real DeepAI key remains inside DeepCodeBridge. The same placeholder is used by the terminal launcher.

### Upstream identity

Requests go to `https://api.deepai.org/deepai_code` by default. The app adds the DeepAI Code headers, including `Api-Key`, `X-DeepAI-Code-Machine` derived from a SHA-256 of the local `IOPlatformUUID`, protocol lane, and an instance identifier. It retries session/health failures and backs off on `429`/`5xx` responses.

## Model routing

- **Routing presets** apply a complete, named mapping in one click:
  - **Unmetered Max Intelligence** — every agent uses `deepseek-v4.1-flash` with native high/xhigh reasoning.
  - **Dual-Speed Hybrid** — Claude Code and Codex stay on DeepSeek for planning; OpenCode, Aider, and generic agents use `gpt-6-luna` for fast search and subagents.
  - **Custom Mapping** — leaves the explicit global and per-CLI mappings untouched.
- A **global override** forces every client onto one model; **per-CLI mappings** take precedence. Editing any mapping automatically switches the preset badge to Custom.
- The model catalog contains the 31 upstream IDs exposed by DeepAI Code; the default is `deepseek-v4.1-flash`.
- Aliases such as `deepseek/deepseek-v4.1-flash-1017` resolve to the canonical upstream ID while preserving the requested name in the inspector.

### Reasoning preservation and failover

- For targets that advertise native reasoning, `reasoning_effort` (`low`, `medium`, `high`, `xhigh`) and Anthropic `thinking` blocks pass through unchanged.
- A target whose schema rejects those keys receives a structured internal thinking/verification directive instead. The proxy never silently downgrades an explicit `xhigh` request.
- Transient `429`, `502`, `503`, connection, and stream-start failures retry with exponential backoff and jitter (five attempts by default).
- A stream that opens but produces no event **before its first event** for 180 seconds is treated as stalled and fails over immediately; a heartbeat or any SSE line keeps a long reasoning turn alive. After the client has received content, a stalled turn is reported instead of replaying a partial answer.
- After those retries, the request fails over **for that turn** through `deepseek/deepseek-v4.1-flash-1017` → `zai/glm-5.3-flash` → `openai/gpt-6-luna`. Only the upstream `model` changes; the inspector still reports the originally requested model.

### Intelligence-preserving payload guard

The hard payload ceiling is `196,608` bytes. At the configurable **175 KB** threshold (96–190 KB in Settings), DeepCodeBridge summarizes older conversation and tool output instead of clipping at random.

- Summaries explicitly retain every file path, function signature, compiler error, and architectural decision.
- The most recent eight turns stay verbatim, along with all system instructions.
- Summarization uses the fast `zai/glm-5.3-flash` model and times out safely.
- If summarization is unavailable, a labelled extractive fallback preserves critical lines and warns that it is extractive.
- The `185 KB` trim budget and `196 KB` hard ceiling remain as last-resort guards. The dashboard gauge shows the largest payload seen in the session.

## CLI configuration

DeepCodeBridge writes only its own provider/keys and preserves unrelated settings. Existing files are backed up before modification under:

```
~/Library/Application Support/DeepCodeBridge/Backups/<label>/<file>.<timestamp>.bak
```

| Client | Target | Writes |
| --- | --- | --- |
| Claude Code | `~/.claude/settings.json` | `ANTHROPIC_BASE_URL`, placeholder key, model env |
| OpenCode | `~/.config/opencode/opencode.jsonc`, `~/.config/opencode/cli.json` | modern `providers.deepaicode` provider, model defaults, and v2 CLI schema |
| Codex CLI | `~/.codex/config.toml` | `[model_providers.deepaicode]` and model settings |
| Aider | `~/.aider.conf.yml` | OpenAI-compatible endpoint and model |

**CLIs → Verify** performs a real small completion through the running bridge, so a green result means the full path works, not just that a file was written. **Auto-sync** reapplies configured clients when the port or selected model changes. Backups are pruned to the most recent 25 per label.

For OpenCode 2, **CLIs → OpenCode 2 runtime** validates or repairs `cli.json` without touching existing keys, reports the background daemon URL from `opencode service status`, and offers start, restart, and stop. Code Mode is the native `execute` tool; the app reports its availability and never writes a separate activation file or an invented Code Mode flag.

## Engine Auto-Bridge

The engine bridge watches for Unity, UnrealEditor, and Godot processes using `NSWorkspace` launch/activate/terminate notifications, polls every three seconds while a project is active, and keeps a slower idle safety net. It resolves the project from process arguments first and falls back to `lsof`/editor-instance metadata.

### Detection

- **Unity**: `-projectPath`, then `EditorInstance.json` and open files; version from `ProjectSettings/ProjectVersion.txt`.
- **Unreal Editor**: `.uproject` in arguments, open files, or the project directory; version from the `EngineAssociation` JSON field.
- **Godot**: `--path` or `project.godot`; binary from `/Applications/Godot.app/Contents/MacOS/Godot`, the process path, or `mdfind`.

Sessions are deduplicated by `(engine, projectPath)`, so reopening the same project does not trigger the automatic pass twice. Use **Re-Sync Project** on the dashboard card or **Re-Sync All** in Settings to run it again.

### What setup writes

All project changes are idempotent and backed up.

**Unity 2021.3 LTS–6.x**

- Adds `com.coplaydev.unity-mcp` to `Packages/manifest.json` unless the official CLI mode is selected.
- Official CLI mode is available for Unity 6+ when the `unity` executable exists. It runs `unity pipeline install` and registers `unity mcp`; if that fails, setup falls back to MCP for Unity instead of claiming success.
- Registers `unity-mcp` as `uvx --from mcpforunityserver mcp-for-unity`.
- The generated agent guide tells the model to use `manage_tools` for dynamic tool groups, keeping the initial tool set small.

**Unreal Engine 5.4–5.9+**

- Checks `Plugins/UEMCP` and `Plugins/UE_MCP_Bridge`.
- When missing, runs the non-interactive ue-mcp installer from the project directory: `npx -y ue-mcp init --yes --json --project=... --clients=claude-code --no-feedback --no-hook --no-skills --no-agent-guides`.
- Ensures the `.uproject` enables `{"Name":"ModelContextProtocol","Enabled":true}` while preserving other plugins.
- Registers `ue-mcp` as `npx -y ue-mcp`.

**Godot 4.x**

- Registers `godot` as `npx -y @coding-solo/godot-mcp`.
- Adds `GODOT_PATH` pointing at the detected executable.

**All engines**

- Writes or merges `.mcp.json` in the project.
- Upserts the server into `~/.claude.json`, `~/.config/opencode/opencode.jsonc`, and `~/.codex/config.toml` without deleting catalog or custom MCP servers.
- Generates `CLAUDE.md` and `AGENTS.md` independently when each is missing. Existing files are never overwritten. The guide includes the exact engine version, detected source directories, engine-specific verification steps, requires verification of scene/node/actor edits through MCP, asks for console/output-log checks, and keeps payloads narrow.

Unreal setup downloads and executes the `ue-mcp` package from npm; Node.js and network access are required. Unity MCP requires `uv`/`uvx` at runtime. Godot MCP requires Node.js and the Godot binary. The app installs project/plugin metadata but does not replace the editor's own package manager or compile plugins for you; restart or refocus the editor after the first install.

### Terminal launch

Choose the preferred terminal and coding CLI in **Settings → Engine Auto-Bridge**:

- Terminal.app, iTerm2, Ghostty, or the built-in console
- Claude Code, OpenCode, or Codex CLI

**Open AI Terminal** writes an executable launch script under `~/Library/Application Support/DeepCodeBridge/Engine/Launch/`, then opens the selected terminal in the project directory. The script exports:

```bash
ANTHROPIC_BASE_URL=http://127.0.0.1:<port>
ANTHROPIC_API_KEY=deepcode-bridge
ANTHROPIC_AUTH_TOKEN=deepcode-bridge
ANTHROPIC_MODEL=<routed model>
OPENAI_BASE_URL=http://127.0.0.1:<port>/v1
OPENAI_API_KEY=deepcode-bridge
```

and finally `exec`s the chosen CLI. Terminal.app is opened through LaunchServices, so it does not require Automation consent. iTerm2 uses AppleScript and may show the standard macOS Automation consent prompt the first time. The engine launcher's built-in console runs a real PTY through `/usr/bin/script` and is a text console, not a complete terminal emulator; for full-screen TUIs use **Studio** (SwiftTerm) or an external terminal.

**Auto-launch an AI session on project open** is off by default. When enabled, it waits for the proxy to be running and only opens a session if the selected CLI is installed.

## Studio workspace

The **Studio** tab is a native agent workspace, not just a log viewer:

- **Embedded terminal** — a real PTY rendered by SwiftTerm. Launch a login shell, Claude Code, OpenCode, or Codex directly in the chosen project directory. The terminal receives `ANTHROPIC_BASE_URL`, `OPENAI_BASE_URL`, placeholder keys, and the routed model, so no shell profile changes are required.
- **Live proxy budget** — the current endpoint, selected model, estimated input tokens, last payload, 196 KB ceiling, and the smart-compaction threshold.
- **Session metrics** — request, streaming, and error counts plus response volume.
- **Active engine** — the Unity, Unreal, or Godot bridge status for the open project.
- **AI checkpoints** — optional automatic Git snapshots before large AI batches and **Rollback Last AI Batch**.

External terminals remain available through the engine launcher. Studio uses its own persistent terminal session and can restart it without stopping the proxy.

### Git checkpoints and rollback

When enabled and the Studio project is inside a Git repository, DeepCodeBridge creates a checkpoint before a request body reaches **96 KB** (at most once every five minutes). It snapshots the full worktree through a temporary index, writes a commit object, and pins it under `refs/deepcodebridge/checkpoints/` without moving `HEAD`, staging files, or creating a visible branch.

**Rollback Last AI Batch** first creates a safety snapshot, verifies the target commit still exists, restores tracked files from the checkpoint, and reports how many newer untracked files were deliberately preserved. Settings also exposes the latest checkpoint and the same rollback action.

## MCP plugins

The **Plugins & MCP** tab includes a curated catalog (filesystem, GitHub, Brave Search, Context7, sequential thinking, Apple tools), arbitrary custom servers, and a live registry browser.

### Trusted discovery store

- Searches the **Official MCP Registry** with debouncing, category filters, and cursor pagination.
- Enriches matching GitHub repositories with stars, last push, license, owner type, and archive status. Results are cached for one hour; unauthenticated GitHub access is rate-limited to 60 requests per hour.
- Assigns **Official**, **High Trust**, **Community**, or **Review Required** badges through `MCPTrustScorer`, and shows capability tags such as **Needs API Key**, **Filesystem Access**, **Shell Execution**, or **Read-Only**, plus the exact npm/PyPI/OCI command or remote URL before installation.
- **Test & Verify** briefly spawns stdio servers (or calls HTTP transports), performs the MCP `initialize` handshake, calls `tools/list`, and reports the exact tool count and approximate token overhead. Missing executables and bad paths are flagged before configuration is written.
- **Install & Sync** prompts for required API keys or headers, runs a dry-run `tools/list`, and writes Claude Code, OpenCode, and Codex configs only after verification succeeds.

### Smart Tool Catalog

Large MCP catalogs are compacted under a configurable token budget (4K–64K, default 32K). Above **35 tools**, descriptions are shortened and presented in capability groups so the model can still navigate the catalog. Tool names, types, enums, required fields, and defaults are always preserved; only verbose descriptions and examples are shortened. Every tool remains callable, unlike lazy-discovery schemes that silently hide tools from the model.

Enable a server, provide any required secrets, and choose which clients receive it. The same backup and merge rules apply. MCP secrets are stored in the Keychain by the app, but are written into each client config because the clients need them to launch the server. Credential badges only check whether an item exists; the protected value is read only when a server is actually tested or synced, so opening **Plugins & MCP** does not trigger a Keychain password prompt.

Project `.mcp.json` entries are merged, not replaced. Global engine upserts use non-destructive merge semantics.

## Agent skills

The **Skills** tab installs reusable workflows as Markdown with YAML frontmatter. Each skill is a self-contained `SKILL.md` with a name, description, and instructions the agent loads only when the task matches.

| Curated skill | Use it for |
| --- | --- |
| `safe-refactor` | Behavior-preserving code changes, verification, and rollback planning |
| `ship-feature` | End-to-end implementation, tests, docs, and release checks |
| `debug-production` | Reproducing failures, narrowing root causes, and proving the fix |
| `code-review` | Risk-first review of diffs, tests, security, and regressions |

Install targets:

- Claude Code: `~/.claude/skills/<slug>/SKILL.md`
- OpenCode: `~/.config/opencode/skills/<slug>/SKILL.md` (or `$XDG_CONFIG_HOME/opencode/skills`)

Every card shows which targets already contain the skill, offers a full-text preview, and can install to either or both roots. The custom creator validates the display name, generates a slug, writes frontmatter, and refuses to overwrite unless explicitly confirmed. Removing a skill deletes only that slug from the selected roots.

## Command firewall

**Settings → Command firewall** installs a guard and an audit trail for each agent:

- **Claude Code** — a `PreToolUse` hook blocks destructive Bash commands before they run, and a `PostToolUse` hook records completed Bash commands to `~/.claude/hooks/deepcodebridge-audit.log` with user-only permissions. Both hooks live under `hooks` in `~/.claude/settings.json`; a blocked command exits with code 2 and prints the reason to stderr.
- **OpenCode** — a plugin at `~/.config/opencode/plugins/deepcodebridge-firewall.js` throws from `tool.execute.before` for destructive commands and appends completed commands from `tool.execute.after` to `~/.config/opencode/deepcodebridge-audit.log`.

The generated guards block root/home recursive deletion, `git reset --hard`, `git clean -fdx`, force pushes, disk formatting, raw device writes, recursive `chmod 777 /`, shutdown/reboot, and fork bombs. They intentionally do not block ordinary deletes such as `rm -rf ./build`. The audit hooks record commands only, never tool output, and never block a completed tool call.

**Install & Verify** checks both shells with `sh -n`, runs a benign command (expects 0), runs a destructive command (expects 2), executes the audit hook against a temporary log, and imports the OpenCode plugin with Node to confirm both handlers. These hooks are a safety net, not a sandbox: they do not stop file writes, network calls, or commands outside the matched patterns. Review the generated files before relying on them.

## Architecture

```
SwiftUI dashboard / menu bar
        │
        ▼
AppState  ──  AppSettings, traffic store, CLI + MCP + engine orchestration
        │
        ▼
NWListener (127.0.0.1)  →  ProxyRouter  →  translators  →  UpstreamClient
                                   │                         │
                                   └── traffic inspector      └── api.deepai.org

EngineWatcher → EngineMCPConfigurator → project + client MCP files
              └→ TerminalLauncher → Terminal.app / iTerm2 / Ghostty / built-in PTY

StudioView → SwiftTerm LocalProcessTerminalView → login shell / agent CLI
          └→ GitCheckpointService → refs/deepcodebridge/checkpoints
```

Key source areas:

- `Sources/DeepCodeBridge/ProxyServer` — HTTP/1.1, connections, SSE, routing
- `Sources/DeepCodeBridge/Translators` — protocol translation, model routing, sanitization, payload guard
- `Sources/DeepCodeBridge/Upstream` — credentials, machine identity, DeepAI client, health
- `Sources/DeepCodeBridge/CLIManager` — detection, installers, config writers, verification, OpenCode 2 runtime
- `Sources/DeepCodeBridge/MCP` — catalog, `MCPRegistryService`, trust scorer, probe, secrets, merge writers
- `Sources/DeepCodeBridge/Engines` — detection, editor setup, project context generation, terminal launch
- `Sources/DeepCodeBridge/Skills` — curated workflow catalog and dual-target installer
- `Sources/DeepCodeBridge/Hooks` — Claude/OpenCode command firewall, post-tool audit generation, and verification
- `Sources/DeepCodeBridge/Git` — worktree checkpoints and reversible rollback
- `Sources/DeepCodeBridge/UI` — dashboard, Studio, menus, inspector, settings, engine views

## Settings and local data

- Settings: `UserDefaults` key `DeepCodeBridge.settings.v1`
- Manual API key: Keychain `com.deepcodebridge.credentials`
- MCP secrets: Keychain `com.deepcodebridge.mcp`
- Config backups: `~/Library/Application Support/DeepCodeBridge/Backups`
- Engine launch scripts: `~/Library/Application Support/DeepCodeBridge/Engine/Launch` (mode `0700`, last 30 kept)
- Git checkpoints: `refs/deepcodebridge/checkpoints/*` plus the last 12 records in `DeepCodeBridge.git.checkpoints.v1`
- Traffic history is in memory only
- Notifications use UserNotifications; **Launch at Login** uses `SMAppService` and is registered only when running as an app bundle

## Security notes

- The listener is bound to `127.0.0.1`, never to a LAN interface.
- Onboarding, notifications, and logs use masked credentials only. The raw IOKit UUID is never displayed or persisted; only a SHA-256-derived fingerprint is used for the upstream machine header.
- The bridge intentionally sends no CORS headers. It is a local CLI API, not a browser API; a wildcard origin would let a web page consume the local DeepAI session.
- CLIs use a placeholder API key; the DeepAI credential is held by the app.
- MCP environment variables and catalog secrets are copied into generated client configs as required by those clients. DeepCodeBridge writes managed CLI/MCP configs and their backups with user-only (`0600`) permissions; keep those paths private.
- Engine setup executes package installers (`npx`, `uvx`, `unity`) from the network. Review commands before enabling auto-setup on untrusted projects.

## Troubleshooting

**`Auth failed` / no credential resolved**

Start the DeepAI Code desktop app and sign in, then click **Re-detect**. If you use a manually pasted key, confirm it is valid and has not expired.

**Port already in use**

Change the port in Settings, or stop the other process. Configured clients are updated automatically when auto-sync is on.

**CLI says it cannot connect**

Confirm the bridge shows **Running**, the CLI is configured for the current port, and the route appears in the Inspector. Use **Verify** to exercise the full request path.

**Engine detected but plugin not ready**

Restart or refocus the editor after the package/plugin install. For Unreal, verify that `npx -y ue-mcp` works in a login shell. For Unity, confirm the package compiles in the Package Manager. Use **Re-Sync Project** after fixing prerequisites.

**JSONC/TOML client config was edited**

Restore the timestamped backup shown by the app, then configure again. DeepCodeBridge preserves unrelated keys, but third-party edits can still invalidate a file.

**Built-in console looks cramped**

It is a PTY text view for quick sessions. Use Terminal.app, iTerm2, or Ghostty for a full-featured TUI.

**A firewall hook did not install**

Confirm the app can write `~/.claude/settings.json` and `~/.config/opencode/plugins/`, then run **Install & Verify** again. The verifier reports the exact failing check. Existing hook arrays are merged; the app does not delete unrelated hooks.

## Known limitations

- During Anthropic Messages and OpenAI Responses streaming, the initial `message_start` / `response.created` usage block is a synthetic estimate. Final usage is exact when the upstream includes it; buffered responses always report upstream usage.
- The Engine Auto-Bridge built-in console is a PTY text view, not a full terminal emulator. **Studio** uses SwiftTerm, and external Terminal.app, iTerm2, or Ghostty remain available for full-screen TUIs.
- Engine auto-bridge discovers editors launched on this Mac. An editor running in a remote container, VM, or another machine is outside its process and filesystem view.
- Traffic history and inspector rows are intentionally in memory only and reset when the app exits.

## Development notes

- `swift test` runs the unit and engine integration suites.
- The app uses Swift 6 strict concurrency; UI and shared state are `@MainActor`, request handling is actor-isolated.
- A debug-only environment hook is available for screenshots: `DCB_INITIAL_TAB=dashboard|studio|models|clis|plugins|skills|inspector|settings`.
- The project prefers merge/upsert writers over rewriting whole client configs. When adding a new client, add a backup label and a targeted patch test.
