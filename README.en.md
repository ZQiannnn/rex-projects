<div align="center">
  <img src="docs/images/icon.png" width="98" alt="Rex Projects">
  <h1>Rex Projects</h1>
  <p><strong>Rex, extended for Claude Code and Codex. A project-based terminal for macOS.</strong></p>
  <p><a href="README.md">简体中文</a> · English</p>
  <p>macOS 15+ · Apple Silicon / Intel · SwiftUI · Ghostty · MIT</p>
</div>

- **[Project-based workspace](#projects-and-sessions)** — The sidebar groups terminals, Git worktrees and agent sessions by project. Press ⌘P to search by project, branch or task title, then jump to a live terminal or resume a conversation in its original directory.
- **[Automatic provider switching](#ai-route)** — Manage providers as you would in CC Switch. Auto mode prefers your official subscription and starts new sessions with your chosen API provider when quota runs low.
- **[IP protection for subscriptions](#egress-protection-and-sandboxing)** — Rex Projects monitors the proxy node for official Claude Code and Codex connections. If the route changes, it pauses the session to prevent direct connections from exposing your public IP.
- **[One session across devices](#multiple-devices-and-iphone)** — Start a task on your Mac and pick up the same terminal on another Mac or your iPhone.

![Rex Projects home with Claude, Codex and Pi grouped by project](docs/images/home-en.png)

[Quick start](#quick-start) · [Projects and sessions](#projects-and-sessions) · [Terminal and shortcuts](#terminal-and-shortcuts) · [AI Route](#ai-route) · [Egress protection and sandboxing](#egress-protection-and-sandboxing) · [Multiple devices and iPhone](#multiple-devices-and-iphone)

## Quick start

1. **Install Rex Projects.** On macOS 15 or later, download the DMG for Apple Silicon (`arm64`) or Intel (`x86_64`) from [GitHub Releases](https://github.com/ZQiannnn/rex-projects/releases). Drag Rex Projects to Applications. To update, replace the previous app without re-signing it.

   **Only if macOS blocks the first launch**, check the source and the release’s `SHA256SUMS`. Once you trust the download, choose **System Settings → Privacy & Security → Open Anyway** or run the command below to clear all extended attributes from the app, including its quarantine flag.

   ```sh
   xattr -cr "/Applications/Rex Projects.app"
   ```

2. **Open the app.** Rex Projects is the only app you need on your Mac. If prompted, complete the one-time terminal setup in Settings → General while online.
3. **Open your first project.** Press ⌘O or drop a folder into the sidebar. Click it to open a login zsh with your own prompt, environment and aliases. Git enables worktree discovery. The app includes Ghostty, its font and a private Python runtime for AI Route.
4. **Add agents as needed.** Install Claude Code, Codex or Pi on the Mac that will run the command. Use a native account or configure an API provider. Pi also requires Node.js. Press ⌘, to check installed tools, change languages or enable launch at login in General. The terminal works without agents.

**App updates.** Rex Projects checks GitHub Releases at launch and every 24 hours by default. The version button in the bottom-right corner turns green when an update is available. Click it to read release notes, check manually or turn off automatic checks. Choose **Update and Restart** to download the matching build, verify its SHA-256 and release signature, and replace the app in a writable folder. Sessions keep running on Rex Server while Rex Projects restarts.

> Screenshots show the actual app with sample projects, sessions, usage, proxy nodes and pairing details.

## Projects and sessions

Yesterday you asked Codex to work on keyboard shortcuts. Today you only remember the project. Press **⌘P**, type `atlas keyboard` and jump back to the live tab or resume the saved conversation in its original directory. On another Mac, you can reconnect to the same running terminal.

| Goal | How it works |
| --- | --- |
| Get back to work | Click a project to reuse its terminal. Paths distinguish identical names. The grid button returns home. The ＋ beside a project always creates a tab. |
| Work on separate branches | Git worktrees appear under their repository, each with its own directory and session. Right-click a local repository to create a branch and worktree from HEAD. This writes to the repository and the new directory. |
| Organize the sidebar | Click the branch icon at the top of the sidebar to show or hide all worktrees in the project tree. The app remembers your choice. Collapse hosts, projects and branches independently. Reorder, rename or remove projects, and hide worktrees. Right-click the local host to restore hidden entries. Removing an entry leaves files and active sessions intact. |
| Find a conversation | ⌘P searches names, paths, branches, agents and titles together. Click a live row to switch tabs. Expand the clock to see history and resume by ID. Right-click a tab or an agent to set or restore its automatic title. |
| See what needs attention | Agents in the lower left lists tasks across connected hosts. Rex events and [OSC 7501](https://www.superlogical.com/rex/docs/build/program-status) provide status updates, with periodic synchronization. Status can be incomplete when tools do not report it. |

**History stays local.** The app matches exact directories of local projects and worktrees against the Codex SQLite index and local Claude and Pi session files. Titles may fall back to the first line of the first prompt. The app does not keep a separate transcript archive. Remote hosts show live tabs only. Check titles before sharing your screen.

## Terminal and shortcuts

![Embedded Ghostty terminal and agent shortcuts](docs/images/workspace-en.png)

Use the buttons beside the project path or their keyboard shortcuts to run in the **current idle zsh pane**, keeping its working directory. When a process is busy, a draft is present or the prompt cannot be recognized safely, the app opens a tab in the project directory on the same host. Buttons in an idle pane type the corresponding short command. Existing aliases and functions take precedence and may bypass AI Route. Use ＋ to explicitly launch through the bundled tools.

| Command | Shortcut | Action |
| --- | --- | --- |
| `cc` / `cl` | ⌥⌘C / ⇧⌥⌘L | Start Claude or continue the latest Claude conversation in this directory |
| `cr` | ⌥⌘R | Choose a Claude conversation |
| `cx` | ⌥⌘X | Start Codex through `codex-auto` |
| `xr` / `xl` | ⇧⌥⌘X / ⌥⌘L | Pick a Codex conversation or resume the last one |
| `pi` | ⌥⌘P | Start local Pi |

| Workspace action | Shortcut |
| --- | --- |
| New terminal / close pane or tab / close window | ⌘T / ⌘W / ⇧⌘W |
| Select a tab / previous or next tab | ⌘1…9 / ⇧⌘← → |
| Split right or down / move focus / zoom pane | ⌘D or ⇧⌘D / ⌥⌘ arrow keys / ⇧⌘F |
| Copy, paste, select all / change font size | ⌘C, ⌘V, ⌘A / ⌘+, ⌘−, ⌘0 |

In a local terminal, press **⌘V** with a PNG or TIFF screenshot on the clipboard to send **Ctrl+V** to an app that supports image paste. Text retains the usual paste protection. When the initial command in a new agent tab exits, the tab returns to interactive zsh in the project directory.

Selecting text copies it. Double-click the title bar to zoom or restore the window. Terminal & UI controls project text size, sidebar width, the Agents section and terminal font size. Embedded [Ghostty](https://github.com/Lakr233/libghostty-spm) uses its own configuration and Maple Mono NF CN.

### What stays alive

```mermaid
flowchart LR
  P["Project directory and path digest"] --> S["Rex Server session"]
  S --> T["PTYs in tabs and panes"]
  T <-->|Unix socket| B["Rust · rex-client"]
  B <-->|VT replay and live I/O| G["Ghostty · Metal"]
  UI["SwiftUI project tree"] -->|Rex CLI| S
```

Rex Server owns terminal processes. The client replays the current screen before switching to live data and keeps up to five recent tabs connected. Another client can take over terminal sizing. Scrollback may be incomplete after reconnection. Only terminal blocks are rendered. Preserve the path digest at the end of the Rex session name when renaming outside the sidebar.

- **Going home, closing the window or quitting the app** leaves running server sessions in place. Quitting removes the menu bar item. Stopping the server or restarting the Mac can end processes.
- **Closing a pane or tab** ends its processes. An idle shell or confirmed idle agent usually closes immediately. Running commands, pending interactions and detected busy children trigger a prompt. Remote and in-process tasks depend on reporting. Unsent input can be lost.
- **Launch at login** defaults to off. When enabled, signing into macOS opens the menu bar app and starts or reuses Rex Server without showing the workspace. Disable it before moving the app.

## AI Route

The bottom bar and menu bar share local settings. Choose modes, providers and models independently for Claude and Codex. Changes apply to **future launches**. Remote commands use the other host’s credentials and settings.

<p align="center"><img src="docs/images/settings-en.png" width="690" alt="AI and egress settings with the Codex approval switch"></p>

| Mode | Behavior |
| --- | --- |
| Auto | A confirmed missing subscription login or API-only login selects the API. With a subscription, any fresh window at or below 5% remaining selects the API. The default freshness limit is 15 minutes. Unknown login status, or missing or stale usage on a signed-in subscription, favors native access. |
| Native | Use the CLI’s own credentials on the execution host. |
| API | Use the selected provider for that agent. Requires a compatible endpoint and key. API charges may apply. |

**Subscription usage.** Codex usage comes from recent local session logs. For Claude Code, start a native subscription session with the built-in `cc`, `cl` or `cr`. No manual statusLine setup is needed. After the first response, Rex Projects shows the remaining five-hour and seven-day allowances when Claude Code reports them. Refresh only reads local data.

If you have no status line, the current session shows the model and remaining quota. An existing user-level status line keeps its own output. Rex Projects leaves your settings files untouched. Project-specific status lines, explicit `--settings` and custom `CLAUDE_CONFIG_DIR` take precedence and may prevent automatic usage updates.

**Providers.** In Settings → AI & Egress, add a Messages endpoint for Claude, a Responses endpoint for Codex or both with a shared key and separate models. Leave the key blank when editing to keep the current one. ⌘S saves and ⌘[ goes back. Selecting a provider leaves your routing mode unchanged.

**Pi models.** Keep Pi’s settings or choose one provider. The launcher queries that provider’s configured endpoints in parallel, filters common non-chat models and merges duplicate IDs. Shared `claude-*` models prefer Messages. Other duplicates prefer Responses. If one endpoint fails the other can still work. Specify a model manually for offline use or endpoints without discovery. Switch with `/model`. Registrations last for the process and leave `models.json` and `auth.json` untouched.

**Skip Codex approvals.** Use the switch on the Codex row in Settings → AI & Egress. Off by default, preserving Codex preferences. When selected, the local launcher passes `--ask-for-approval never` for interactive `cx`, `xr`, `xl` and resume by ID. Commands within existing permissions can execute immediately. Requests needing additional permissions fail. Both the Codex sandbox and the network restrictions below remain in effect. This setting leaves explicit approval flags, noninteractive commands, existing sessions and separate invocations of `codex` alone.

## Egress protection and sandboxing

**Keep Claude Code and Codex on your trusted proxy node whenever they connect to official services, from launch until the session ends.**

Suppose Clash switches nodes while Codex is working. Once Rex Projects detects the change, it closes protected connections and pauses Codex. When the original node passes verification again, Codex resumes automatically. You may need to retry an interrupted request.

<p align="center"><img src="docs/images/egress-en.png" width="610" alt="Egress protection with Clash Verge Rev active and detected local clients listed below"></p>

1. Go to **Settings → AI & Egress → Manage Clash Controllers**. Click **Detect** and import your client, or enter your Clash or Mihomo controller address and secret.
2. Click **Verify and Save**, then **Verify and Switch**. Check the node before confirming.
3. Start Claude Code or Codex from the project’s **＋** menu. Restart any sessions that were already running when you enabled protection.

**The sandbox prevents accidental direct connections.** Rex Projects checks the route at launch and throughout the session. If the proxy goes offline, the macOS network sandbox blocks the protected session and its child processes from connecting directly to official services. Your browser and other independent apps keep their usual network settings.

**Local development.** Sessions protected by Clearpath, Nikki or a Clash controller allow TCP loopback access (`localhost`, `127.0.0.1`, `::1`) by default. You can start development servers and databases before the session. Common proxy ports and local proxy and controller ports identified at launch remain restricted. Other local services can relay traffic. If you don't trust them, set `AI_ROUTE_LOOPBACK=0` before launching the protected CLI to restrict loopback access to the session's own proxy.

**HTTP and MCP.** The selected proxy routes ordinary HTTP requests after the egress check. Private MCP endpoints need no separate configuration in Rex. Prefer HTTPS because plain HTTP is unencrypted. The gate rejects plain HTTP to protected AI hosts. HTTP request bodies require `Content-Length`. Chunked uploads and protocol upgrades are unsupported. After upgrading or changing proxy ports, launch a fresh CLI process to load the new rules. Reconnecting to a terminal keeps its existing rules.

Verification uses the route and node reported by Clash. The public IP behind the same node can still change.

## Multiple devices and iPhone

**Start a task on one Mac and pick it up on another Mac or your iPhone.** Files and processes stay on the original Mac. Keep it awake and online with the session running to reconnect to the same terminal.

<p align="center"><img src="docs/images/devices-en.png" width="690" alt="Hosts settings showing a sample pairing QR code, HTTPS address and Add Another Mac form"></p>

On the Mac running the task, open **Settings → Hosts** and click **Enable and Sign In**. Use the same Tailscale account on every device.

- **Other Macs** — In Rex Projects, open **Settings → Hosts**. Enter a host name and the HTTPS address shown on the original Mac, then click **Add and Connect**. Repeat for each Mac you want to access.
- **iPhone** — Open Rex, choose **Add Host**, scan the QR code on the original Mac and select your session.

## Local development builds

If Rex Projects is installed in `/Applications`, run `./dev.sh` to build, check and switch to the current checkout. The script backs up the release in `~/Library/Application Support/Rex Projects/Backups/` and keeps your projects, terminal server and login entry. Save pending settings first. The script waits for the previous app to quit before launching the development build. It uses ad hoc signing when no development identity is configured.

Click **DEV** at the bottom right to see the build time. Automatic checks are off by default. Checking releases only shows release information. Run `./dev.sh` again to install local changes.

## Testing updates locally

Run `./test-update.sh` from the repository root. It compiles the current update UI in a separate version `0.0.0` app under `.build` without creating a tag. Click the green button at the bottom right to open the popover. **Update and Restart** replaces only this test copy with the latest signed GitHub release and opens it. That release reads your usual projects and settings. The installed app and normal build remain unchanged.

Run `./test-update.sh --live` to verify the download, signature, swap and rollback in a temporary directory. It simulates a failed launch without opening the app.

## License

Original code is available under [MIT](LICENSE). See [third-party notices](THIRD_PARTY.md) for dependency terms. Rex Projects is independent of the official Rex team. Third-party software, services and trademarks belong to their respective owners.
