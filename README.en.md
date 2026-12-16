<div align="center">
  <img src="docs/images/icon.png" width="98" alt="Rex Projects">
  <h1>Rex Projects</h1>
  <p><strong>Keep terminals, worktrees and AI sessions with the projects they belong to.</strong></p>
  <p><a href="README.md">简体中文</a> · English</p>
  <p>macOS 15+ · Apple Silicon / Intel · SwiftUI · Ghostty · MIT</p>
</div>

![Rex Projects home with Claude, Codex and Pi grouped by project](docs/images/home-en.png)

Yesterday you asked Codex to work on keyboard shortcuts. Today you only remember the project. Press **⌘P**, type `atlas keyboard` and jump back to the live tab or resume the saved conversation in its original directory. On another Mac, you can reconnect to the same running terminal.

[Quick start](#quick-start) · [Projects and sessions](#projects-and-sessions) · [Terminal and shortcuts](#terminal-and-shortcuts) · [AI Route](#ai-route) · [Egress protection and sandboxing](#egress-protection-and-sandboxing) · [Two Macs and an iPhone](#two-macs-and-an-iphone) · [Build and release](#build-and-release)

## Quick start

1. **Install Rex Projects.** On macOS 15 or later, choose the DMG for Apple Silicon (`arm64`) or Intel (`x86_64`) from [GitHub Releases](https://github.com/ZQiannnn/rex-projects/releases). Drag the app to Applications. If no release is available yet, [build from source](#build-and-release). Automated builds are ad hoc signed without Apple notarization.
2. **No separate Rex desktop app is required.** If you have a working Rex Server or a personal build with an embedded server, open a project directly. On a new Mac, click **Install Terminal Service** in Settings → General. The app downloads an approximately 81 MB macOS disk image from [Rex](https://www.superlogical.com/rex/download), verifies the SHA-256 digest, vendor signature and architecture, and installs only the server. Setup needs an Internet connection once.
3. **Open your first project.** Press ⌘O or drop a folder into the sidebar. Click it to open a login zsh with your own prompt, environment and aliases. Git enables worktree discovery. The app includes Ghostty, its font and a private Python runtime for AI Route.
4. **Add agents as needed.** Install Claude Code, Codex or Pi on the Mac that will run the command. Use a native account or configure an API provider. Pi also requires Node.js. Press ⌘, to check installed tools, change languages or enable launch at login in General. The terminal works without agents.

> Screenshots show the app with sample projects, tasks, terminal output, proxy nodes and usage figures.

## Projects and sessions

| Goal | How it works |
| --- | --- |
| Get back to work | Click a project to reuse its terminal. Paths distinguish identical names. The grid button returns home. The ＋ beside a project always creates a tab. |
| Work on separate branches | Git worktrees appear under their repository, each with its own directory and session. Right-click a local repository to create a branch and worktree from HEAD. This writes to the repository and the new directory. |
| Organize the sidebar | Collapse hosts, projects and branches independently. Reorder, rename or remove projects, and hide worktrees. Right-click the local host to restore hidden entries. Removing an entry leaves files and active sessions intact. |
| Find a conversation | ⌘P searches names, paths, branches, agents and titles together. Click a live row to switch tabs. Expand the clock to see history and resume by ID. Right-click a tab or an agent to set or restore its automatic title. |
| See what needs attention | Agents in the lower left lists tasks across connected hosts. Rex events and [OSC 7501](https://www.superlogical.com/rex/docs/build/program-status) provide status updates, with periodic synchronization. Status can be incomplete when tools do not report it. |

**History stays local.** The app matches exact directories of local projects and worktrees against the Codex SQLite index and local Claude and Pi session files. Titles may fall back to the first line of the first prompt. The app does not keep a separate transcript archive. Remote hosts show live tabs only. Check titles before sharing your screen.

## Terminal and shortcuts

![Embedded Ghostty terminal and agent shortcuts](docs/images/workspace-en.png)

Use the buttons beside the project path or their keyboard shortcuts to run in the **current idle zsh pane**, keeping its working directory. When a process is busy, a draft is present or the prompt cannot be recognized safely, the app opens a tab in the project directory on the same host. Buttons in an idle pane type the corresponding short command. Existing aliases and functions take precedence and may bypass AI Route. Use ＋ to explicitly launch through the bundled tools.

| Command | Shortcut | Action |
| --- | --- | --- |
| `cc` / `fcc` | ⌥⌘C / ⌥⌘F | Start Claude or request Fable if supported by your account or provider |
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

**Usage data.** Codex usage comes from recent local session logs. Claude needs its statusLine to pass usage information to `ai-route statusline` or `record-claude`. Missing data is shown explicitly. Refreshing does not send a prompt. The app leaves existing statusLine configuration in your hands.

**Providers.** In Settings → AI & Egress, add a Messages endpoint for Claude, a Responses endpoint for Codex or both with a shared key and separate models. Leave the key blank when editing to keep the current one. ⌘S saves and ⌘[ goes back. Selecting a provider leaves your routing mode unchanged.

**Pi models.** Keep Pi’s settings or choose one provider. The launcher queries that provider’s configured endpoints in parallel, filters common non-chat models and merges duplicate IDs. Shared `claude-*` models prefer Messages. Other duplicates prefer Responses. If one endpoint fails the other can still work. Specify a model manually for offline use or endpoints without discovery. Switch with `/model`. Registrations last for the process and leave `models.json` and `auth.json` untouched.

**Skip Codex approvals.** Use the switch on the Codex row in Settings → AI & Egress. Off by default, preserving Codex preferences. When selected, the local launcher passes `--ask-for-approval never` for interactive `cx`, `xr`, `xl` and resume by ID. Commands within existing permissions can execute immediately. Requests needing additional permissions fail. Both the Codex sandbox and the network restrictions below remain in effect. This setting leaves explicit approval flags, noninteractive commands, existing sessions and separate invocations of `codex` alone.

## Egress protection and sandboxing

**AI Route checks the selected AI service policy. The macOS sandbox controls outbound access for the entire launched session.** They have different scopes. Rex Projects leaves system proxy settings and independent terminals, browsers and other apps alone. Git, tests and shells started by a protected agent inherit its network restrictions.

### Connect Clash or Mihomo

1. Open Settings → AI & Egress → Manage Clash Controllers. Auto-detection checks known local configuration paths for Clash Verge Rev, Clash Party, ClashX, Mihomo, FlClash and others. Discovered configurations still require validation. The app does not scan LAN ports or rewrite your rules.
2. Manual setup usually needs a controller address such as `127.0.0.1:9090` and a secret. Local, private and Tailscale-range IPv4 addresses and supported local Unix control sockets are accepted. Use plain HTTP only on a trusted network. HTTPS verifies certificates.
3. **The controller reports policy. The proxy carries the traffic.** Both must be on the same host. The app prefers `mixed-port` and then the HTTP `port`. Remote proxies need LAN access enabled. A SOCKS-only configuration is insufficient. Proxy authentication, if enabled, requires its own username and password in addition to the controller secret.
4. Verify and Save checks the rules and tries CONNECT to `api.anthropic.com:443`. Saving leaves the active policy unchanged. Switching checks the port and full node chain again. You can keep several profiles. Finish protected sessions before switching if possible.

The generic Clash API, Clearpath and Nikki paths use the session sandbox below. The dedicated Clearpath adapter also checks its helper, TUN and mixed port. Legacy LumaRoute compatibility monitors native Claude only and lacks this session isolation. Unlinked sessions run without this extra sandbox.

### Following a cx launch

```mermaid
flowchart TD
  A["cx → codex-auto"] --> B["AI Route selects native or provider"]
  B --> C{"Controller and trusted chain agree?"}
  C -- No --> X["Refuse launch"]
  C -- Yes --> D["Start a loopback proxy outside the sandbox"]
  D --> E["Codex and descendants under sandbox-exec"]
  E -->|HTTP CONNECT| F{"Proxy revalidates policy"}
  F -- Fail --> Z["Refuse tunnel"]
  F -- Pass --> G{"Explicit direct provider host and port?"}
  G -- No --> H["Clash HTTP or mixed port → client routing rules"]
  G -- Yes --> I["System route → configured HTTPS endpoint"]
  W["Continuous checks"] -->|Mismatch| J["Disconnect tracked clients and pause main process"]
```

**1. Validate policy.** The [policy checker](Route/mihomo_guard.py) reads `/configs`, `/rules`, `/proxies` and `/connections`. Rule mode is required. It checks recognized rules for `api.anthropic.com`, `api.openai.com` and `chatgpt.com` against one policy group. GitHub and other development domains can follow their own routes.

- Recognized rules include domain, suffix, keyword and the `category-ai-!cn` rule set. For that set the checker also queries `/providers/rules` to confirm it is populated. A catch-all MATCH alone fails validation.
- The checker follows the current Selector, URLTest or Fallback selection down to a concrete node. It remembers the entire chain, for example `AI → Region → Node A`. Moving to Node B in the same group counts as a mismatch. DIRECT, REJECT and ambiguous paths fail.
- Reported active flows for those AI hosts must match the chain. Remote generic controllers filter by the local source IP. **The check relies on the controller’s report.** It cannot simulate the entire rules engine, prove membership of every domain in a rule set or independently establish the public exit IP.

**2. Constrain the process.** A [session proxy](Route/clearpath_gate.py) listens outside the sandbox on a random `127.0.0.1` port. The [launcher](Route/session_tools.py) sets upper- and lowercase HTTP, HTTPS and ALL_PROXY variables to that proxy and starts the CLI with `sandbox-exec`. The profile allows other operations by default, denies outbound IP connections and selectively permits local TCP. Tools ignoring proxy variables may lose connectivity. The profile adds no filesystem restrictions or machine-wide controls.

**3. Check each tunnel.** On a new CONNECT the proxy revalidates policy before forwarding through the HTTP proxy on the controller host. TLS remains between the client and destination. Rex Projects does not decrypt HTTPS. Ordinary development traffic follows Clash’s own rules. Failure of the upstream proxy does not trigger a direct Internet fallback.

| Exception | Scope |
| --- | --- |
| Development loopback | By default, newly started local TCP services are reachable. Common proxy ports and most ports already listening at launch are blocked. Recognized local databases have exceptions. This is a startup snapshot. An unreliable snapshot restricts access to the session proxy. Run `AI_ROUTE_LOOPBACK=0 codex-auto` to request that stricter behavior. |
| SSH and Git | Development mode supplies CONNECT forwarding for SSH, SCP, SFTP and default Git SSH. The original clients handle identities and host keys. Custom SSH commands may need separate configuration. |
| Direct provider | Only explicitly selected HTTPS host and port pairs use the system route, public or private. The proxy cannot restrict encrypted URL paths. Other ports on that host are refused. The three protected official hosts cannot be direct providers. Policy checks still apply. |
| Private MCP | No exception by default. A user-owned `Route/local-endpoints.json` with mode `0600` may specify `mcp_url`. Only HTTP GET/POST to one exact RFC 1918 IPv4 address, port and `/mcp` path is accepted, one request per connection, through the upstream tunnel. |
| Nested agents | A child reuses the parent proxy after a session marker, signed handshake and ancestry check. New direct endpoints must also match the selected provider. A failed handshake rejects the launch. |

**4. Keep watching.** The [watcher](Route/egress.py) targets a 0.5-second interval. Controller timeouts can delay detection. On loss of connectivity or a policy mismatch it disconnects tracked proxy clients and sends `SIGSTOP` to the managed main process. Once the original policy verifies again it sends `SIGCONT`. It does not suspend every descendant. Interrupted requests may need retries. Relaunch after switching or disabling a profile because a running process retains its sandbox.

> **Scope**　Protection applies to managed processes started through the relevant launchers. It cannot retroactively cover older terminals, external daemons or separate apps. It is not a complete isolation mechanism for hostile code. Consider local services, existing interprocess channels and the delay between checks.

## Two Macs and an iPhone

1. Install Rex Projects on both Macs and complete the terminal service setup if prompted. In Hosts give each Mac a distinct name, enable Tailscale and sign in with the same account. Access defaults to your account. Check the current scope shown in the panel.
2. If HTTPS is disabled, check MagicDNS and HTTPS Certificates in [Tailscale DNS settings](https://login.tailscale.com/admin/dns), then start sign-in again. Wait for the certificate and copy the HTTPS address shown in the app.
3. On the other Mac, add a remote host with a label and that address. Configure both directions separately if needed. Use the node URL in place of a gateway IP. Rex on iPhone can scan the QR code with the same account. The code contains only the address. The phone shows Rex sessions, while the custom sidebar stays on the Mac.

Rex `cp` reads the other host’s catalog including names, absolute paths and hidden entries. Rex `forward` carries the remote Unix terminal socket. Only connect trusted hosts. If a catalog is unavailable, only existing sessions can appear. Manage projects, worktrees and CLI installations on their owning Mac. Validate cross-device and phone pairing on your own tailnet.

## Data, migration and troubleshooting

General → Open Data Folder points to `~/Library/Application Support/Rex Projects/`.

| Location | Contents |
| --- | --- |
| `Server/Rex Server.app` | The on-demand terminal service persists across app updates. |
| `catalog.json` | Project paths, display names, worktrees and hidden entries |
| `Route/` | Routing, providers, keys and controller credentials. Sensitive files use owner-only access and are stored outside Keychain. |
| `RouteState/` and `Backups/` | Watcher records and pre-migration backups. Backups can contain keys. Keep them private. |
| `~/Library/Caches/Rex Projects/claude/` and UserDefaults | Claude usage cache and separate language, appearance and app preferences |

On first use, the backend checks legacy `~/.config/ai-route` and `~/.cache/ai-route` directories, backs up data before migration and keeps compatibility links. Conflicting data or unexpected links stop migration. Avoid running both login items. Before uninstalling, disable launch at login and turn off built-in Tailscale if you want to end remote access.

- **Missing shortcuts**　Open a new project terminal. The app leaves existing shells and external terminals alone. For installations in `~/Applications`, `zsh install-shortcuts.sh` optionally exposes `cx`, `xr` and `xl` to other terminals. Preview legacy AI Route links with `zsh link-commands.sh` before adding `--apply`.
- **Missing server**　Use Settings → General to install the terminal service. The first download needs access to the vendor image. If verification fails, setup stops. Check connectivity, available disk space and the app version.
- **Paused connection**　Check rule mode, the final node, proxy port and credentials. Restore the original chain or confirm a new configuration and relaunch. Keep credentials, full configurations and real conversations out of issues.

## Build and release

Use Xcode 26 or a compatible Swift 6.2+ toolchain, Rust/Cargo with edition 2024 support, Git and Python 3. The preparation script downloads and verifies standalone Python 3.12 and Maple Mono for your architecture. The first build fetches pinned GhosttyKit and Cargo dependencies.

```sh
git clone https://github.com/ZQiannnn/rex-projects.git
cd rex-projects
bash .github/prepare-macos.sh
source .build/deps/paths.env
export REX_SIGN_IDENTITY=-
./build.sh install
open "$HOME/Applications/Rex Projects.app"
```

Run `./build.sh` to build into `.build/` without installing. For a persistent local identity, unset `REX_SIGN_IDENTITY` and run `zsh signing.sh init` once. This creates a local signing identity in your login keychain. For personal builds with permission to use the installed server, `REX_EMBED_SERVER=1` enables copying the vendor-signed server after verification. Public builds disable that option.

```sh
./test.sh
cargo test --manifest-path Bridge/Cargo.toml --locked --release
zsh Tests/bundle.zsh
zsh Tests/server-install.zsh
(cd Route && python3 -B -m unittest discover)
./test.sh --rex
python3 -B Tests/pi_sync.py ".build/Rex Projects.app"
```

The last two tests require Rex Server and Pi respectively. The integration checks use isolated sockets, temporary directories and simulated model endpoints. Some tests require a macOS environment that permits local listeners, process queries and `sandbox-exec`.

The [Release workflow](.github/workflows/release.yml) runs on version tags in `vMAJOR.MINOR.PATCH` format. Ordinary pushes do not publish releases. Separate native [GitHub macOS runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) compile Swift and Rust in Release mode, validate signatures, architecture and runtime, and package a DMG. Only after both jobs pass does the workflow create a GitHub Release with both images and `SHA256SUMS`.

## License

Original code is available under [MIT](LICENSE). See [third-party notices](THIRD_PARTY.md) for dependency terms. Rex Projects is independent of the official Rex team. Third-party software, services and trademarks belong to their respective owners.
