<div align="center">
  <img src="docs/images/icon.png" width="98" alt="Rex Projects">
  <h1>Rex Projects</h1>
  <p><strong>Rex, extended. A project-based macOS terminal for Claude Code, Codex and Pi.</strong></p>
  <p><a href="README.md">简体中文</a> · English</p>
  <p>macOS 15+ · Apple Silicon / Intel · SwiftUI · Ghostty · MIT</p>
</div>

- **[Project-based workspace](#projects-and-sessions)** — Keep terminals, Git worktrees and agent conversations together. Press ⌘P to find a project, branch or task across Macs and jump to its pane.
- **[Automatic provider switching](#ai-route)** — Manage providers as in CC Switch. Claude and Codex can each use a subscription first and switch new sessions to an API provider when quota runs low. Pi can combine models from both endpoints of one provider.
- **[IP protection for subscriptions](#egress-protection-and-sandboxing)** — Monitor the proxy path to official Claude Code and Codex services. Protected sessions pause when the trusted route changes and resume once it passes verification.
- **[One session across devices](#multiple-devices-and-iphone)** — Start on one Mac and use the same terminal from another Mac or an iPhone. Files and processes stay on the original host.

![Rex Projects home with Claude, Codex and Pi grouped by project](docs/images/home-en.png)

[Quick start](#quick-start) · [Projects and sessions](#projects-and-sessions) · [Agents and history](#agents-and-history) · [Terminal and shortcuts](#terminal-and-shortcuts) · [AI Route](#ai-route) · [Egress protection and sandboxing](#egress-protection-and-sandboxing) · [Multiple devices and iPhone](#multiple-devices-and-iphone)

## Quick start

1. **Install Rex Projects.** Download the DMG for Apple Silicon (`arm64`) or Intel (`x86_64`) from the [latest release](https://github.com/ZQiannnn/rex-projects/releases/latest). Open it and drag Rex Projects to Applications.

   **Only if macOS blocks the first launch**, check the source and the release’s `SHA256SUMS`. Once you trust the download, choose **System Settings → Privacy & Security → Open Anyway** or run the command below to clear all extended attributes from the app, including its quarantine flag.

   ```sh
   xattr -cr "/Applications/Rex Projects.app"
   ```

2. **Open the app.** Rex Projects is the only app you need on your Mac. If Rex Server is missing, complete the one-time setup in Settings → General while online. The app downloads and checks the official disk image, extracts the server and verifies its signature.
3. **Open your first project.** Press ⌘O or drop a folder into the sidebar. Click it to open a login zsh with your own prompt, environment and aliases. Git enables worktree discovery. The app includes Ghostty, its font and a private Python runtime for AI Route.
4. **Add agents as needed.** Install Claude Code, Codex or Pi on the Mac that will run the command. Use a native account or configure an API provider. Pi also requires Node.js. Press ⌘, to check installed tools, change languages or enable launch at login in General. The terminal works without agents.

**App updates.** Rex Projects checks GitHub Releases at launch and every 24 hours by default. The version button in the bottom-right corner turns green when an update is available. Click it to read release notes, check manually or turn off automatic checks. Choose **Update and Restart** to download the matching build, verify its SHA-256 and release signature, and replace the app in a writable folder. Sessions keep running on Rex Server while Rex Projects restarts.

> Screenshots show the actual app with sample projects, sessions, usage, proxy nodes and pairing details.

## Projects and sessions

Press **⌘P** and type `atlas keyboard` to find “Add keyboard navigation” in atlas. Combine a host, project, path, branch, agent or task title in the same search. Click the project to reuse its terminal or the task to jump to its pane.

| Goal | Action |
| --- | --- |
| Switch hosts | Click a host below the search field to jump to its section. Use **+N** to search additional hosts or **All** to return to the top. |
| Reduce clutter | The waveform shows only projects with open terminals. The branch button toggles worktrees. Both settings persist across launches. Collapse hosts, projects and branches independently. |
| Open a new terminal | Click **＋** beside a project for a new tab. The grid button returns home and leaves terminals running. |
| Work on separate branches | Right-click a local repository to create a branch and worktree from HEAD. The new directory appears under its repository with independent terminals and sessions. |
| Organize projects | Sort, rename or remove projects and hide worktrees. Right-click the local host to restore hidden entries. Removing a project keeps files and sessions intact. |
| Name a task | Right-click a tab or an Agents entry to rename it or restore its automatic title. The tab icon follows the agent in the focused pane. |

## Agents and history

Press **⌥⌘2** to see which tasks need input, which are running and which have finished. Click a row to focus its pane on the corresponding Mac. Press **⌥⌘1** to return to the project tree, where a compact Agents list is still available at the bottom.

![Agents across Macs grouped by status alongside live and saved conversations matching atlas](docs/images/agents-en.png)

- **Get notified.** When Rex Projects is in the background and an agent starts waiting for input, macOS can notify you. Allow notifications and click the alert to return to the pane.
- **Continue a conversation.** Click the clock on the home screen or open History below Agents. Rex Projects checks the original host for an existing session first. It focuses the live pane when available and resumes an ended conversation by ID in its original directory.
- **Tell similar tasks apart.** When session IDs are available, Agents shows one entry per conversation. Independent forks can share a title and still appear separately. The project tree keeps all open tabs.
- **Clean up history.** Select one or more local records. Claude and Pi files move to Trash. Codex originals still referenced by forks are archived. Other Codex conversations are permanently deleted after confirmation. Remote history supports search and resume. Keep `Rex Projects.app` in `/Applications` or `~/Applications` on the remote Mac so the history reader can locate it.

History covers project and worktree directories added on each host. Codex titles come from its SQLite index. Claude and Pi titles come from session files and may fall back to the first line of the initial prompt. Rex Projects keeps no separate transcript archive.

Status comes from Rex events, [OSC 7501](https://www.superlogical.com/rex/docs/build/program-status) and periodic refreshes. Tools that omit updates can leave gaps. Pi launched through Rex Projects registers its session ID and reports its title and activity. Use `/reload` to refresh the extension in an existing Pi process. If the Node `UNDICI-EHPA` warning still interrupts typing, exit Pi and resume from History. The updated launcher suppresses only that experimental warning and preserves the proxy and other diagnostics.

## Terminal and shortcuts

![Embedded Ghostty terminal and agent shortcuts](docs/images/workspace-en.png)

Use the buttons beside the project path or their keyboard shortcuts to run in the **current idle zsh pane**, keeping its working directory. When a process is busy, a draft is present or the prompt cannot be recognized safely, the app opens a tab in the project directory on the same host. Buttons in an idle pane type the corresponding short command. Existing aliases and functions take precedence and may bypass AI Route. Use ＋ to explicitly launch through the bundled tools.

| Command | Shortcut | Action |
| --- | --- | --- |
| `cc` / `cl` | ⌥⌘C / ⇧⌥⌘L | Start Claude or continue the latest Claude conversation in this directory |
| `cr` | ⌥⌘R | Choose a Claude conversation |
| `cx` | ⌥⌘X | Start Codex through `codex-auto` |
| `xr` / `xl` | ⇧⌥⌘X / ⌥⌘L | Pick a Codex conversation or resume the last one |
| `pi` | ⌥⌘P | Start Pi |

| Workspace action | Shortcut |
| --- | --- |
| Return to workspace home and keep sessions open | ⇧⌘H |
| New terminal / close pane or tab / close window | ⌘T / ⌘W / ⇧⌘W |
| Projects / Agents view | ⌥⌘1 / ⌥⌘2 |
| Select a tab / previous or next tab | ⌘1…9 / ⇧⌘← → |
| Split right or down / move focus / zoom pane | ⌘D or ⇧⌘D / ⌥⌘ arrow keys / ⇧⌘F |
| Copy, paste, select all / change font size | ⌘C, ⌘V, ⌘A / ⌘+, ⌘−, ⌘0 |

In a local terminal, press **⌘V** with a PNG or TIFF screenshot on the clipboard to send **Ctrl+V** to an app that supports image paste. Text retains the usual paste protection. When the initial command in a new agent tab exits, the tab returns to interactive zsh in the project directory.

Hover over a file path or web address in the terminal to underline it. Double-click to select the full address or **⌘-click** to open it. Web links open in the default browser and local folders open in Finder. Images load at full resolution. Click a local HTML link in a Codex reply to preview it or choose **Open in Browser**. Markdown opens in a rendered view with a Source button in the top right. Press Esc to close the preview.

Selecting text copies it. Double-click empty title bar space outside the tabs to zoom or restore the window. Click the Agents heading at the bottom left to expand or collapse the list. Terminal & UI controls project text size, sidebar width and terminal font size. Embedded [Ghostty](https://github.com/Lakr233/libghostty-spm) uses its own configuration and Maple Mono NF CN.

### What stays alive

```mermaid
flowchart LR
  P["Project directory and path digest"] --> S["Rex Server session"]
  S --> T["PTYs in tabs and panes"]
  T <-->|Unix socket| B["Rust · rex-bridge"]
  B <-->|VT replay and live I/O| G["Ghostty · Metal"]
  UI["SwiftUI project tree"] -->|Rex CLI| S
```

Rex Server owns terminal processes. The client sends keepalives even when the keyboard is idle. The client replays the current screen before switching to live data and keeps up to five recent tabs connected. Another client can take over terminal sizing. Scrollback may be incomplete after reconnection. Only terminal blocks are rendered. Preserve the path digest at the end of the Rex session name when renaming outside the sidebar.

- **Going home, closing the window or quitting the app** leaves running server sessions in place. Quitting removes the menu bar item. Stopping the server or restarting the Mac can end processes.
- **Closing a pane or tab** ends its processes. Idle shells and agents marked Idle or Completed can close directly. Unread results, running commands, pending interactions and detected busy children still trigger a prompt. Closing a whole tab checks each pane. Remote and in-process tasks depend on reporting. Unsent input can be lost.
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

**Pi models.** Keep Pi’s settings or choose one provider. With Pi’s own settings, starting or resuming a session honors a direct route only when the HTTPS base URL in `models.json` matches a provider explicitly marked for direct access. Conflicting rules for the same host and port keep traffic on the proxy. The launcher queries that provider’s configured endpoints in parallel, filters common non-chat models and merges duplicate IDs. Shared `claude-*` models prefer Messages. Other duplicates prefer Responses. If one endpoint fails the other can still work. Specify a model manually for offline use or endpoints without discovery. Switch with `/model`. Registrations last for the process and leave `models.json` and `auth.json` untouched.

**Skip Codex approvals.** Use the switch on the Codex row in Settings → AI & Egress. Off by default, preserving Codex preferences. When selected, the local launcher passes `--ask-for-approval never` for interactive `cx`, `xr`, `xl` and resume by ID. Commands within existing permissions can execute immediately. Requests needing additional permissions fail. Both the Codex sandbox and the network restrictions below remain in effect. This setting leaves explicit approval flags, noninteractive commands, existing sessions and separate invocations of `codex` alone.

## Egress protection and sandboxing

**Keep Claude Code and Codex on your trusted proxy node whenever they connect to official services, from launch until the session ends.**

Suppose Clash switches nodes while Codex is working. Once Rex Projects detects the change, it closes protected connections and pauses Codex. When the original node passes verification again, Codex resumes automatically. You may need to retry an interrupted request.

<p align="center"><img src="docs/images/egress-en.png" width="610" alt="Egress protection with Clash Verge Rev active and detected local clients listed below"></p>

1. Go to **Settings → AI & Egress → Manage Clash Controllers**. Click **Detect** and import your client, or enter your Clash or Mihomo controller address and secret.
2. Click **Verify and Save**, then **Verify and Switch**. Check the node before confirming.
3. Start Claude Code or Codex from the project’s **＋** menu. Restart any sessions that were already running when you enabled protection.

Use the switch beside the shield in the bottom bar to protect new local sessions. Turning it off keeps the trusted node saved. Turning it back on verifies the route first. Running sessions keep their existing protection, including child processes started within a protected session.

**The sandbox prevents accidental direct connections.** Rex Projects checks the route at launch and throughout the session. If the proxy goes offline, the macOS network sandbox blocks the protected session and its child processes from connecting directly to official services. Your browser and other independent apps keep their usual network settings.

**Local development.** Sessions protected by Clearpath, Nikki or a Clash controller allow TCP loopback access (`localhost`, `127.0.0.1`, `::1`) by default. You can start development servers and databases before the session. Common proxy ports and local proxy and controller ports identified at launch remain restricted. Other local services can relay traffic. If you don't trust them, set `AI_ROUTE_LOOPBACK=0` before launching the protected CLI to restrict loopback access to the session's own proxy.

**HTTP and MCP.** The selected proxy routes ordinary HTTP requests after the egress check. Private MCP endpoints need no separate configuration in Rex. Prefer HTTPS because plain HTTP is unencrypted. The gate rejects plain HTTP to protected AI hosts. HTTP request bodies require `Content-Length`. Chunked uploads and protocol upgrades are unsupported. After upgrading or changing proxy ports, launch a fresh CLI process to load the new rules. Reconnecting to a terminal keeps its existing rules.

Verification uses the route and node reported by Clash. The public IP behind the same node can still change.

## Multiple devices and iPhone

**Start a task on one Mac and pick it up on another Mac or your iPhone.** Files and processes stay on the original Mac. Keep it awake and online with the session running to reconnect to the same terminal.

<p align="center"><img src="docs/images/devices-en.png" width="690" alt="Hosts settings showing a sample pairing QR code, HTTPS address and Add Another Mac form"></p>

On each Mac, open **Settings → Hosts** and click **Enable and Sign In** with the same Tailscale account. Each Mac uses one built-in node for incoming and outgoing connections. If prompted, enable **DNS → HTTPS Certificates** in the Tailscale admin console and retry. The QR code appears automatically once the certificate is ready.

- **Other Macs** — In Rex Projects, open **Settings → Hosts**. Enter a host name and the HTTPS address shown on the original Mac, then click **Add and Connect**. Repeat for each Mac you want to access.
- **iPhone** — Open Rex, choose **Add Host**, scan the QR code on the original Mac and select your session.

Select a project, then look for the task in its window titles. While Rex Projects runs on the original Mac, it shares the task title reported by Claude, Codex or Pi in each single-pane window. Manual names and split-window labels stay unchanged.

**Manage hosts.** Right-click a remote host to edit its name or address, disconnect or remove it. Use the **…** menu to collapse sections while staying connected. A host you disconnect stays disconnected across launches until you reconnect it from **Hosts** at the bottom of the sidebar.

## License

Original code is available under [MIT](LICENSE). See [third-party notices](THIRD_PARTY.md) for dependency terms. Rex Projects is independent of the official Rex team. Third-party software, services and trademarks belong to their respective owners.
