<p align="center"><img src="assets/icon.svg" width="88" height="88" alt="DeepCodeBridge icon"></p>

# DeepCodeBridge

DeepCodeBridge is a native macOS menu-bar app that puts one local API in front of **DeepAI Code** and wires that API into Claude Code, OpenCode, Codex CLI, Aider, and MCP-enabled editor agents.

It is a protocol bridge, not a model: the app translates OpenAI Chat Completions, OpenAI Responses, and Anthropic Messages requests into the upstream DeepAI Code protocol, authenticates with your local DeepAI session, and keeps every coding CLI pointed at `127.0.0.1`.

![DeepCodeBridge dashboard showing the running loopback bridge, detected DeepAI session, and model routing presets](assets/dashboard.png)

**New install?** Start with the [step-by-step build and setup guide](#build-install-and-set-up-from-source). It covers prerequisites, building the app yourself, credentials, CLIs, MCP, skills, safety hooks, and game-engine setup.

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
- Node.js 18+ and npm for `npx`-based MCP servers and CLI installations
- OpenCode 2.0 or newer if you use `cli.json`, the background daemon, or native Code Mode
- `uv`/`uvx` only if you use the Unity MCP bridge

The checked-in app was built on macOS with Swift 6.4 and Xcode 27. The package itself declares `.macOS(.v15)`.

## Build, install, and set up from source

> **No prebuilt `.app`, DMG, package, or release archive is distributed.** This is deliberate: you can read the networking, credential, and hook code before running it. Build the app locally with the steps below instead of trusting an unofficial binary from a mirror.

The self-contained `.app` is assembled on the Mac that will run it. The build is ad-hoc signed, runs only on your user account, and keeps all configuration in your home folder. Every client configuration is backed up before DeepCodeBridge changes it.

### 1. Check the prerequisites

- **macOS 15 or newer** on Apple silicon or Intel.
- **Xcode 16 or newer** with the Swift 6 toolchain. Xcode from the App Store is the least surprising option. If you only have Command Line Tools and `swift --version` is below 6, install Xcode and select it:

  ```bash
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  xcode-select -p
  ```

- **Node.js 18 or newer with npm** for Claude Code, OpenCode, Codex CLI, and `npx`-based MCP servers. [Homebrew](https://brew.sh) is the simplest install path:

  ```bash
  brew install node
  node --version
  npm --version
  ```

- **uv/uvx** only if you plan to use Unity MCP: `brew install uv`.
- **Git** is included with Xcode's command-line tools and is needed for source checkpoints in Studio.

Verify the build tools before continuing:

```bash
xcode-select -p
swift --version
git --version
node --version
npm --version
```

Do not install global npm packages with `sudo`. If npm reports a permissions error, fix the npm prefix or use a Node installation owned by your user account.

### 2. Build and validate the app

```bash
git clone https://github.com/liamwalker2236/DeepCodeBridge.git
cd DeepCodeBridge
swift build
swift test
./Scripts/build-app.sh
```

The build takes a few minutes on the first run. `swift test` should finish with **60 tests and 0 failures** on this release, and a clean build has no warnings. `Scripts/build-app.sh` compiles the release binary, assembles `DeepCodeBridge.app`, copies the icon and `Info.plist`, and ad-hoc signs the bundle.

The app is not a plain command-line executable. Use the assembled bundle so notifications, the menu-bar item, and **Launch at Login** can work.

Tests cover JSON/SSE handling, translation, routing, stall detection, smart tool-catalog compaction, a real stdio MCP handshake and `tools/list` inventory, registry command/trust mapping, credential masking and onboarding states, generated shell and OpenCode before/after safety hooks, OpenCode 2 `cli.json` handling, project context generation, Git checkpoint rollback, config writers, backups, engine detection, project-file patches, terminal quoting, and settings persistence.

### 3. Install the bundle you just built

Quit an older copy, copy the locally built bundle into Applications, and launch it:

```bash
pkill -x DeepCodeBridge 2>/dev/null || true
ditto DeepCodeBridge.app /Applications/DeepCodeBridge.app
open /Applications/DeepCodeBridge.app
```

You can also drag `DeepCodeBridge.app` into **Applications** in Finder. If macOS refuses the copy because of folder permissions, use an administrator account or copy it through Finder rather than running the app with elevated privileges.

Because the bundle is assembled locally, it is not quarantined and should launch without a Gatekeeper prompt. Keep the source checkout so you can rebuild the bundle after future changes; do not replace it with an app downloaded from an unofficial source.

### 4. First launch and permissions

1. Launch DeepCodeBridge from **Applications**. The dashboard opens and a menu-bar icon appears.
2. Keep **Start the bridge when DeepCodeBridge opens** enabled. The default listener is `http://127.0.0.1:8787`; it is never exposed to your LAN.
3. macOS may ask for notification permission. Allow it if you want completion and engine alerts; denying it does not affect the proxy.
4. The app may ask for access to a selected project folder, or for Automation access if you choose iTerm2 as the engine terminal. Both prompts are optional and only appear when that feature is used.
5. Normal home-folder projects do not require Full Disk Access. You do not need to run the app as root.
6. If you enable **Launch at Login** later, macOS may list DeepCodeBridge under **System Settings → General → Login Items**. Approve it there if login launching is blocked.

The bridge starts on launch. You can quit it from the menu-bar icon, and it can be reopened from Applications at any time. If you close the dashboard window, click the menu-bar icon and use the window button (**Open Dashboard**) to bring it back.

### 5. Connect your DeepAI Code account

Sign in to the DeepAI Code desktop app first if you have it installed; DeepCodeBridge can reuse that local session. Otherwise, have a DeepAI API key ready.

1. Open **Settings → DeepAI session**.
2. The app scans automatically and shows **Detected**, a fallback result, or **Not found**.
3. Click **Re-detect** after signing in to DeepAI Code or after moving an account file.
4. If detection still fails, turn on **Manual API key**, paste the key, and click **Save key**. The key is stored in the macOS Keychain under `com.deepcodebridge.credentials`, never in UserDefaults or a project file. The screen shows only a masked value.
5. A manual key takes precedence over auto-detection. Turn the manual option off to return to automatic scanning, or click **Forget** to delete the saved key.
6. Wait for the session card to report a valid account before configuring clients.

#### Credential sources

Auto-detection checks, in order:

- the app's Keychain item
- `~/.deepai-code/userdata/secrets/deepai-account.bin` and `.json`
- `~/.deepai-code/userdata/deepai/pi/deepai/auth.json` and `~/.deepai-code/userdata/deepai/dsh/auth.json`
- Application Support variants of the DeepAI Code account file
- `DEEPAI_API_KEY` and related environment variables
- common DeepAI Code Keychain service names

Only a valid-looking key is accepted. The app never logs or displays the full key. Hardware identity comes from IOKit's `IOPlatformUUID`; the raw UUID is hashed before it leaves the app and only the hash prefix is shown in diagnostics.

### 6. Verify the bridge

With the app running and credentials accepted, confirm the listener from Terminal:

```bash
curl -fsS http://127.0.0.1:8787/health
curl -fsS http://127.0.0.1:8787/v1/models
```

The health response should include `"status":"ok"`, the bridge version, and a model count. `hasAPIKey` should be `true`. If the request fails, confirm the app shows **Running** and check whether another process owns port 8787:

```bash
lsof -nP -iTCP:8787 -sTCP:LISTEN
```

Exercise the complete translation path with a small Chat Completions request. The local placeholder key is intentionally not your DeepAI key; the app injects the real credential upstream:

```bash
curl -fsS http://127.0.0.1:8787/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer deepcode-bridge" \
  -d '{"model":"deepseek-v4.1-flash","messages":[{"role":"user","content":"Reply with OK."}],"stream":false}'
```

If this returns `401`, reconnect the DeepAI session. If it returns `429`, wait for the retry window or switch models. Successful requests appear in the **Inspector** with source, routed model, latency, and payload size.

### 7. Choose the default model and routing

1. Open **Models** and select the model that new client configurations should use. `DeepSeek V4.1 Flash` is the default; every model card shows its context window and whether it is unmetered.
2. In **Settings → Routing behavior**, choose a preset: **Unmetered Max Intelligence**, **Dual-Speed Hybrid**, or **Custom Mapping**. Presets apply the complete mapping in one click.
3. Leave **Auto-sync client configs when proxy settings change** on if you want configured clients rewritten after a port or default-model change. Otherwise click **Configure** again after changing those values.
4. The default failover chain is `deepseek/deepseek-v4.1-flash-1017` → `zai/glm-5.3-flash` → `openai/gpt-6-luna`. It is used for `429`, `502`, `503`, and stalled-stream failures.

Choose the model before configuring the CLIs so they inherit the model you actually want.

### 8. Install and configure the coding agents

Install only the clients you use. Every command is user-owned and does not require `sudo`:

```bash
npm install -g @anthropic-ai/claude-code@latest
npm install -g opencode-ai@latest
npm install -g @openai/codex@latest
brew install aider
# Aider fallback if Homebrew is unavailable:
python3 -m pip install --user --upgrade aider-chat
```

Confirm the executable is visible:

```bash
claude --version
opencode --version
codex --version
aider --version
```

In DeepCodeBridge:

1. Open **CLIs**. The app detects installed commands and shows their versions.
2. Click **Install** beside any supported client that is missing, or use the commands above if you prefer your own package manager.
3. Click **Configure** for each client you want to route through DeepCodeBridge.
4. Click **Verify** to run a real completion through the bridge. A green result proves the client config, local API, translation, and DeepAI credential all work.
5. Restart any terminal or agent process that was already open before the configuration changed.

| Client | Launch command | Configuration written | Base URL |
| --- | --- | --- | --- |
| Claude Code | `claude` | `~/.claude/settings.json` | `http://127.0.0.1:8787` (no `/v1`) |
| OpenCode | `opencode` | `~/.config/opencode/opencode.jsonc` and `cli.json` | `http://127.0.0.1:8787/v1` |
| Codex CLI | `codex` | `~/.codex/config.toml` | `http://127.0.0.1:8787/v1` |
| Aider | `aider` | `~/.aider.conf.yml` | `http://127.0.0.1:8787/v1` |

Claude Code, OpenCode, Codex, and Aider all use the literal placeholder key `deepcode-bridge`; the app supplies the real DeepAI credential. Do not replace that placeholder with your upstream key in a client configuration.

OpenCode 2 users should also open **CLIs → OpenCode 2 runtime**, start the background service if Code Mode is unavailable, and restart OpenCode. The runtime card reports the daemon URL and Code Mode status without changing unrelated OpenCode settings.

If you launch DeepCodeBridge from Finder, it does not inherit your interactive shell PATH. It searches `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `~/.local/bin`, `~/.bun/bin`, `~/.npm-global/bin`, and `~/.cargo/bin`. For an nvm/asdf/Volta installation, link the executable into a searched directory:

```bash
mkdir -p "$HOME/.local/bin"
for cli in claude opencode codex aider; do
  if command -v "$cli" >/dev/null 2>&1; then
    ln -sf "$(command -v "$cli")" "$HOME/.local/bin/$cli"
  fi
done
```

For another OpenAI-compatible tool that is not in the CLIs list, point it at the bridge in its own settings:

```bash
OPENAI_BASE_URL=http://127.0.0.1:8787/v1
OPENAI_API_KEY=deepcode-bridge
```

For an Anthropic-compatible tool, omit the `/v1` suffix:

```bash
ANTHROPIC_BASE_URL=http://127.0.0.1:8787
ANTHROPIC_API_KEY=deepcode-bridge
```

### 9. Add MCP servers

1. Open **Plugins & MCP**.
2. Choose a curated server, create a custom server, or search the **Official MCP Registry**.
3. Read the trust badge, launch command, and capability tags before enabling anything. Official status is a signal, not a guarantee that a third-party package is safe.
4. Enter any required API key or environment variable. These values are stored in the Keychain under `com.deepcodebridge.mcp` and are copied only into the client configuration files that need them.
5. Click **Test & Verify**. The app starts a stdio server or calls the remote endpoint, performs the MCP `initialize` handshake, and calls `tools/list` before writing config.
6. Select Claude Code, OpenCode, and/or Codex, then click **Install & Sync** and restart the selected clients.

Global MCP configuration is merged into `~/.claude.json`, `~/.config/opencode/opencode.jsonc`, and `~/.codex/config.toml`; unrelated servers and client settings are preserved. A project-level `.mcp.json` can be used for servers that should only apply inside one repository. Never commit MCP keys or generated configs that contain secrets.

Node.js is required for `npx`-based servers; Unity MCP also needs `uvx`. **Test & Verify** is the fastest way to distinguish a missing executable, bad package, bad path, or credential problem.

### 10. Install agent skills

1. Open **Skills**.
2. Preview a curated skill and click **Install** for Claude Code, OpenCode, or both.
3. Start a new Claude/OpenCode session so the agent can discover the new `SKILL.md`.

Skills are installed as:

```text
~/.claude/skills/<slug>/SKILL.md
~/.config/opencode/skills/<slug>/SKILL.md
```

If `XDG_CONFIG_HOME` is set, the OpenCode path follows that root instead. **Create custom skill** validates the name, generates a slug, writes YAML frontmatter, and refuses to overwrite an existing skill unless you confirm.

### 11. Install the command firewall and audit hooks

1. Open **Settings → Command firewall**.
2. Enable **Claude Code firewall + audit** and/or **OpenCode before/after hooks**.
3. Click **Install & verify**. The verifier checks both shell scripts with `sh -n`, runs benign and destructive commands (expecting exit 0 and 2), runs the post-tool audit against a temporary log, and imports the OpenCode plugin with Node.
4. Start a new Claude Code or OpenCode session. Hooks generally are not applied to processes that were already running.

Claude Code receives `PreToolUse` and `PostToolUse` hooks in `~/.claude/settings.json`. The scripts and log live in `~/.claude/hooks/`. OpenCode receives a merged plugin at `~/.config/opencode/plugins/deepcodebridge-firewall.js` and writes `~/.config/opencode/deepcodebridge-audit.log`.

The audit hook records the command and timestamp only. It never records tool output and is created with user-only (`0600`) permissions. The firewall is a guardrail, not a sandbox: it cannot stop file writes, network requests, or every command pattern. Review the generated scripts before relying on them.

### 12. Connect Unity, Unreal, or Godot

1. Open **Settings → Engine Auto-Bridge** and confirm **Auto-configure newly opened projects** is enabled.
2. Choose the **Preferred terminal** and **Preferred CLI** used by the launcher: Terminal.app, iTerm2, Ghostty, or the built-in console, and Claude Code, OpenCode, or Codex CLI.
3. Leave **Auto-launch an AI session on project open** off until the basic project setup has been verified.
4. Open a Unity, Unreal, or Godot project in its editor. DeepCodeBridge detects the running editor and shows the project on the dashboard.
5. Wait for the bridge card to finish, review its log, then restart or refocus the editor if a package/plugin was installed. Click **Re-Sync Project** if prerequisites were missing on the first pass.

Engine prerequisites:

- **Unity:** Unity 2021.3 LTS–6.x. MCP for Unity needs `uv`/`uvx`; optional Unity 6+ official CLI mode needs a `unity` executable and runs `unity pipeline install`.
- **Unreal Engine:** UE 5.4+ with Node.js and network access for the `ue-mcp` installer.
- **Godot:** Godot 4.x at `/Applications/Godot.app/Contents/MacOS/Godot` (or a detected process path) and Node.js for the Godot MCP server.

All project changes are idempotent and backed up. Setup can add a Unity package or enable the Unreal `ModelContextProtocol` plugin, merge `.mcp.json`, upsert the server into the three global client configs, and generate missing `CLAUDE.md` and `AGENTS.md` files. It never overwrites an existing agent guide. See [Engine Auto-Bridge](#engine-auto-bridge) for the exact writes per engine.

### 13. Set up Studio, checkpoints, and macOS integration

- Open **Studio**, choose a project folder, and launch a login shell, Claude Code, OpenCode, or Codex in the embedded SwiftTerm terminal. The terminal already receives the loopback endpoint and placeholder key; no shell-profile changes are required.
- Git checkpoints require the project to be inside a Git repository. Run `git init` in the project if necessary. DeepCodeBridge snapshots the worktree before large AI batches without touching `HEAD`, the index, or your branch, and **Rollback Last AI Batch** creates a safety snapshot first.
- In **Settings → Automation & recovery**, keep **Git checkpoints before large AI batches**, **Native completion and approval alerts**, and optionally **Launch DeepCodeBridge at login** enabled. Launch at Login works only for the packaged `.app`, not a raw `.build` executable.
- The **Inspector** is the first place to look when a request behaves unexpectedly: it shows source detection, requested/routed model, sanitized parameters, status, latency, streaming state, and payload size.

### Updating DeepCodeBridge

Re-run the same local build and replace the installed bundle. Settings, keychain items, client configs, and checkpoint records are preserved.

```bash
cd DeepCodeBridge
git pull --ff-only
swift test
./Scripts/build-app.sh
pkill -x DeepCodeBridge 2>/dev/null || true
ditto DeepCodeBridge.app /Applications/DeepCodeBridge.app
open /Applications/DeepCodeBridge.app
```

After an update, re-run **Install & verify** for the command firewall if its scripts changed.

### Uninstalling

1. Quit DeepCodeBridge from the menu-bar icon. Disable **Launch at Login** first if it is enabled.
2. Remove `/Applications/DeepCodeBridge.app`.
3. Optionally restore each client configuration from `~/Library/Application Support/DeepCodeBridge/Backups/`, or remove the `deepaicode` provider entries manually. Delete the app's Keychain items `com.deepcodebridge.credentials` and `com.deepcodebridge.mcp` in **Keychain Access** if you do not plan to reinstall.
4. Remove the generated firewall files if you enabled them:

   ```bash
   rm -f ~/.claude/hooks/deepcodebridge-firewall.sh
   rm -f ~/.claude/hooks/deepcodebridge-audit.sh
   rm -f ~/.claude/hooks/deepcodebridge-audit.log
   rm -f ~/.config/opencode/plugins/deepcodebridge-firewall.js
   rm -f ~/.config/opencode/deepcodebridge-audit.log
   ```

   Then remove the corresponding DeepCodeBridge entries from `~/.claude/settings.json`. The app merges hook arrays and does not delete unrelated hooks.
5. If you want to remove all local app state, run `defaults delete org.deepai.deepcodebridge` and remove `~/Library/Application Support/DeepCodeBridge`. Backups contain copies of client configuration and may contain credentials, so delete that folder carefully.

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

**Install & verify** checks both shells with `sh -n`, runs a benign command (expects 0), runs a destructive command (expects 2), executes the audit hook against a temporary log, and imports the OpenCode plugin with Node to confirm both handlers. These hooks are a safety net, not a sandbox: they do not stop file writes, network calls, or commands outside the matched patterns. Review the generated files before relying on them.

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

Confirm the app can write `~/.claude/settings.json` and `~/.config/opencode/plugins/`, then run **Install & verify** again. The verifier reports the exact failing check. Existing hook arrays are merged; the app does not delete unrelated hooks.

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
