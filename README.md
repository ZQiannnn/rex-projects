<div align="center">
  <img src="docs/images/icon.png" width="98" alt="Rex Projects">
  <h1>Rex Projects</h1>
  <p><strong>把终端、Worktree 和 AI 会话放回各自的项目里。</strong></p>
  <p>简体中文 · <a href="README.en.md">English</a></p>
  <p>macOS 15+ · Apple Silicon / Intel · SwiftUI · Ghostty · MIT</p>
</div>

![Rex Projects 首页，按项目展示 Claude、Codex 和 Pi 会话](docs/images/home-zh.png)

昨天让 Codex 改键盘导航，今天只记得项目名？按 **⌘P**，输入 `atlas 键盘`。正在运行的任务可以直接切回，已经结束的对话可以在原目录按 ID 恢复。换到另一台 Mac，也可以连回仍在运行的终端。

[快速开始](#快速开始) · [项目与会话](#项目与会话) · [终端和快捷键](#终端和快捷键) · [AI Route](#ai-route) · [出口保护与沙箱](#出口保护与沙箱) · [两台 Mac 与 iPhone](#两台-mac-与-iphone) · [构建与发布](#构建与发布)

## 快速开始

1. **安装 Rex Projects。** 在 macOS 15 或更新系统上，从 [GitHub Releases](https://github.com/ZQiannnn/rex-projects/releases) 选择与 Mac 匹配的 DMG。Apple Silicon 选 `arm64`，Intel 选 `x86_64`。将应用拖入“应用程序”。如果还没有发布版本，可[从源码构建](#构建与发布)。自动构建使用临时签名，未经 Apple 公证。
2. **无需另装 Rex 桌面端。** 已有可用 Rex Server 或使用内置服务的自用版时，直接打开项目。新 Mac 首次运行标签版时，在「设置 → 通用」点击「安装终端服务」。应用从 [Rex 官方](https://www.superlogical.com/rex/download)下载约 81 MB 的 macOS 镜像，校验 SHA-256、厂商签名和架构后只安装 Server。首次下载需要联网，后续启动直接复用。
3. **打开第一个项目。** 按 ⌘O 或把文件夹拖进侧栏。点击项目进入登录式 zsh，沿用你的提示符、环境和已有别名。Git 用于发现 Worktree。Ghostty、字体和 AI Route 的专用 Python 已随应用提供。
4. **按需启用 Agent。** 在执行命令的 Mac 安装 Claude Code、Codex 或 Pi，使用原生账号或配置 API 供应商。Pi 还需要 Node.js。按 ⌘, 打开「通用」检查组件、选择语言和设置登录时启动。终端可以独立使用。

> 截图来自应用的实际界面。项目名、任务、终端输出、节点和额度均为演示数据。

## 项目与会话

| 你想做的事 | 操作和结果 |
| --- | --- |
| 回到项目 | 点击项目会复用已有终端。项目名相同也能用目录区分。点网格图标回首页，点项目旁的 ＋ 始终新开标签。 |
| 同时开发多个分支 | Git Worktree 嵌套在仓库下，各有自己的目录和会话。右键本机仓库可从 HEAD 创建新分支和 Worktree，这会写入仓库和新目录。 |
| 整理侧栏 | 主机、项目、分支分别折叠。支持排序、改显示名、移除项目或隐藏 Worktree。右键本机名可恢复隐藏项。移除清单条目会保留磁盘文件和已有会话。 |
| 找回一段对话 | ⌘P 组合搜索项目、路径、分支、Agent 和标题。点状态行切到现有标签，点时钟展开历史，点历史行新开标签并恢复。右键标签或 Agents 条目可命名，也可恢复自动标题。 |
| 看谁在等你 | 左下角 Agents 汇总已连接主机的任务标题和状态。通过 Rex 事件和 [OSC 7501](https://www.superlogical.com/rex/docs/build/program-status) 接收更新，另有定期同步。未上报状态的任务可能无法准确判断。 |

**历史范围。** 只为本机已添加的目录匹配历史。Codex 读取本地 SQLite 索引，Claude 和 Pi 从本地会话文件提取标题，必要时显示首条提问的第一行。应用不另存整段对话。远端仅展示实时标签。截图或共享屏幕前请留意标题中的信息。

## 终端和快捷键

![内嵌 Ghostty 的项目工作区和 Agent 快捷入口](docs/images/workspace-zh.png)

项目路径旁的按钮和快捷键优先在**当前空闲的 zsh 分屏**运行，沿用当前目录。如果有命令在跑、提示符前有未发出的输入，或无法可靠识别提示符，会在同一主机的项目目录新建标签。当前分屏的按钮会输入相应简码，已有同名别名和函数优先。自定义简码可能绕过 AI Route。要明确使用内置启动器，请从 ＋ 新建标签。

| 简码 | 快捷键 | 操作 |
| --- | --- | --- |
| `cc` / `fcc` | ⌥⌘C / ⌥⌘F | 启动 Claude / 指定 Fable 模型，需账号或供应商支持 |
| `cr` | ⌥⌘R | 选择 Claude 历史会话 |
| `cx` | ⌥⌘X | 通过 `codex-auto` 启动 Codex |
| `xr` / `xl` | ⇧⌥⌘X / ⌥⌘L | 选择 Codex 历史会话 / 继续最近一次会话 |
| `pi` | ⌥⌘P | 启动本机 Pi |

| 工作区 | 快捷键 |
| --- | --- |
| 新建终端 / 关闭当前分屏或标签 / 关闭窗口 | ⌘T / ⌘W / ⇧⌘W |
| 选择指定标签 / 上一个或下一个标签 | ⌘1…9 / ⇧⌘← → |
| 向右或向下分屏 / 移动焦点 / 放大当前分屏 | ⌘D 或 ⇧⌘D / ⌥⌘方向键 / ⇧⌘F |
| 复制、粘贴、全选 / 调整终端字号 | ⌘C、⌘V、⌘A / ⌘+、⌘−、⌘0 |

拖选文字自动复制，双击顶栏放大或还原窗口。在「外观与终端」调整项目字号、侧栏宽度、Agents 展开状态和终端字号。应用自带的 [Ghostty](https://github.com/Lakr233/libghostty-spm) 使用独立配置与 Maple Mono NF CN。

### 窗口和进程的关系

```mermaid
flowchart LR
  P["项目目录 + 路径摘要"] --> S["Rex Server 会话"]
  S --> T["标签和分屏中的 PTY"]
  T <-->|Unix socket| B["Rust · rex-client"]
  B <-->|VT 回放和实时输入输出| G["Ghostty · Metal"]
  UI["SwiftUI 项目树"] -->|Rex CLI| S
```

Rex Server 持有终端进程。重新连接时先回放终端画面，再切到实时流，最近 5 个标签可保持连接。其他客户端也能接管终端尺寸。重连后滚动历史可能不完整，目前只渲染终端块。请保留 Rex 会话名末尾的路径摘要，改名建议在侧栏操作。

- **回首页、关窗口或退出应用**会保留仍在 Server 上运行的会话。退出应用也会关闭菜单栏。停止 Server 或重启 Mac 可能结束进程。
- **关闭分屏或标签**会结束其中的进程。空闲 shell 和已确认空闲的 Agent 通常直接关闭。仍在执行命令、等待操作或检测到活跃子进程时会询问。远端任务及进程内的子任务取决于状态上报，未发送的输入可能丢失。
- **登录时启动**默认关闭。开启后，当前用户登录 macOS 时会启动菜单栏并启动或复用终端服务，工作区保持隐藏。移走应用前请关闭登录项。

## AI Route

底栏和菜单栏共享本机配置。Claude 和 Codex 可以分别选模式、供应商和模型。修改影响**下一次启动**，远端命令使用执行主机自己的设置和凭据。

<p align="center"><img src="docs/images/settings-zh.png" width="690" alt="AI 与出口设置，包含 Codex 跳过审批和控制器入口"></p>

| 模式 | 选择依据 |
| --- | --- |
| 自动 | 未登录订阅或仅使用 API Key 时选择 API。订阅已登录且有效额度窗口中有一项剩余 ≤ 5% 时选择 API。默认缓存有效期 15 分钟。登录状态无法确认，或订阅已登录但额度缺失、过期时，优先原生。 |
| 原生 | 使用执行主机上的 CLI 认证。 |
| API | 使用为该 Agent 选定的供应商。需要对应协议地址和密钥，可能产生 API 费用。 |

**额度从哪里来。** Codex 从近期本地会话日志读取额度。Claude 需要让 statusLine 将使用量传给 `ai-route statusline` 或 `record-claude`。没有数据时会显示暂无记录，刷新不会发送模型请求。已有 statusLine 时请保留其配置，应用不会自动覆盖它。

**管理供应商。** 在「设置 → AI 与出口」里添加供应商。Claude 使用 Messages，Codex 使用 Responses，可以只配一端，也可以共用密钥并分别指定地址与模型。编辑已有项时密钥留空会保留原值。⌘S 保存，⌘[ 返回。选择一家供应商不会自动把模式切到 API。

**Pi 的模型列表。** 选择「Pi 原有配置」或指定一家供应商。指定后，启动器并行请求这家供应商的两个已配置模型端点，过滤常见非对话模型，按 ID 去重。重复的 `claude-*` 优先走 Messages，其他重复项优先走 Responses。一个端点不可用时仍可用另一个。离线或不支持模型发现时可手填模型。用 `/model` 切换。模型仅在进程中注册，不改写 Pi 的 `models.json` 和 `auth.json`。

**Codex 跳过审批。** 在「设置 → AI 与出口」的 Codex 行右侧切换。默认关闭，沿用 Codex 自身配置。勾选后，本机内置启动器对 `cx`、`xr`、`xl` 和按 ID 恢复的交互会话传入 `--ask-for-approval never`。命令在已有权限内可直接执行，权限不够会失败。此选项保留 Codex 自身的沙箱，也不关闭下面的网络限制。显式审批参数、非交互命令、已启动的会话及独立安装的 `codex` 不受此偏好控制。

## 出口保护与沙箱

**AI Route 判断哪条 AI 服务策略链可信，macOS 沙箱限制这一整个会话能怎样联网。** 两者范围不同。普通终端、浏览器和其他独立应用不会被 Rex Projects 改写系统代理。受保护 Agent 派生的 Git、测试脚本和子 Shell 也会继承网络限制。

### 接入 Clash 或 Mihomo

1. 打开「设置 → AI 与出口 → 管理 Clash 控制器」。自动检测读取已知的本机配置位置，覆盖 Clash Verge Rev、Clash Party、ClashX、Mihomo、FlClash 等。检测到文件后仍需验证。应用不会扫描局域网端口或改写客户端规则。
2. 手动配置通常只需控制器地址（如 `127.0.0.1:9090`）和密钥。支持本机、私网 IPv4 和 Tailscale 地址段，以及受支持的本机 Unix 控制套接字。HTTP 控制器只适合可信网络，HTTPS 会校验证书。
3. **控制器负责检查，代理负责转发。** 两者须在同一台机器。程序优先读取 `mixed-port`，其次是 HTTP `port`。远端需允许局域网代理。仅 SOCKS 端口不够。若代理要求认证，另外填写代理用户名和密码。控制器密钥不能替代这组凭据。
4. 「验证并保存」会检查规则并尝试一次到 `api.anthropic.com:443` 的 CONNECT。保存不改变当前出口。切换时再核对端口和完整节点链。支持保存多套配置。切换前建议先结束旧的受保护会话。

通用 Clash API、Clearpath 和 Nikki 使用下面的会话沙箱。Clearpath 专用适配还会检查 helper、TUN 和混合端口。旧版 LumaRoute 兼容路径仅监看原生 Claude，不提供同等的会话隔离。未启用联动时不会自动套用该沙箱。

### 从一次 cx 启动看数据流

```mermaid
flowchart TD
  A["cx → codex-auto"] --> B["AI Route 选择原生或供应商"]
  B --> C{"控制器状态与可信链一致？"}
  C -- 否 --> X["拒绝启动"]
  C -- 是 --> D["沙箱外启动本次会话的回环代理"]
  D --> E["sandbox-exec 内的 Codex 和子进程"]
  E -->|HTTP CONNECT| F{"回环代理再次验证"}
  F -- 失败 --> Z["拒绝本次隧道"]
  F -- 通过 --> G{"显式直连的供应商主机和端口？"}
  G -- 否 --> H["Clash HTTP 或混合端口 → 由客户端规则分流"]
  G -- 是 --> I["系统路由 → 指定 HTTPS 端点"]
  W["运行中持续检查"] -->|失配| J["断开已跟踪连接并暂停主进程"]
```

**第一步，验证策略。** [策略检查](Route/mihomo_guard.py)读取 `/configs`、`/rules`、`/proxies` 和 `/connections`。控制器须处于 Rule 模式。程序只针对 `api.anthropic.com`、`api.openai.com`、`chatgpt.com` 检查可识别的规则是否指向同一策略组，不要求 GitHub 或所有开发域名走 AI 节点。

- 支持显式域名、后缀、关键词和已识别的 `category-ai-!cn` 规则集。规则集路径还会查询 `/providers/rules` 确认已加载。只靠兜底 MATCH 无法通过验证。
- 沿 Selector、URLTest、Fallback 的当前选择逐层找到具体节点。保存的是完整链，例如 `AI → Region → Node A`。换到同组的 Node B 也会触发失配。DIRECT、REJECT 和无法确定单一节点的链无法通过。
- 对控制器能识别到的上述 AI 活跃连接，核对实际连接链。远程通用控制器按本机源 IP 筛选。**检查依赖控制器报告**，不逐条模拟整个规则引擎，不独立测量公网 IP，也不能证明规则集包含每一个域名。

**第二步，限制进程。** [会话代理](Route/clearpath_gate.py)在沙箱外监听 `127.0.0.1` 随机端口。[启动器](Route/session_tools.py)把大小写 HTTP、HTTPS 和 ALL_PROXY 变量指向它，再通过 `sandbox-exec` 启动 CLI。配置默认允许其他操作，拒绝直接向 IP 建立出站连接，再按规则开放本机 TCP。忽略代理变量的程序可能联网失败。该规则不限制文件读写，也不对整台 Mac 生效。

**第三步，逐次放行。** 新的 CONNECT 会先核对策略，再通过控制器同主机上的 HTTP 代理转发。TLS 由客户端和目标端点建立，Rex Projects 不解密 HTTPS 内容。普通开发流量仍按 Clash 自己的规则分流。上游故障时没有自动改走公网的后备通道。

| 例外 | 实际边界 |
| --- | --- |
| 开发机回环 | 默认允许访问新启动的本机 TCP 服务，阻止常用代理端口和启动时已监听的大多数端口。识别出的本地数据库有例外。这只是启动时的快照。无法可靠读取时仅开放本次代理。用 `AI_ROUTE_LOOPBACK=0 codex-auto` 可对这次启动收紧到仅本次代理。 |
| SSH 和 Git | 开发模式为 SSH、SCP、SFTP 及默认 Git SSH 提供经 CONNECT 的转发。原客户端仍处理身份和主机密钥。已有自定义 SSH 命令可能需要单独适配。 |
| 供应商直连 | 仅为明确勾选的 HTTPS 主机和端口走系统路由，允许公网或私网。匹配范围是主机与端口，无法限定加密后的 URL 路径。同主机其他端口会被拒绝。上述三个官方目标不能设为直连，策略检查仍然执行。 |
| 私网 MCP | 默认没有例外。可在权限 `0600` 的 `Route/local-endpoints.json` 指定 `mcp_url`，只接受固定 RFC 1918 IPv4、端口及 `/mcp` 的 HTTP GET/POST，每连接一个请求，仍经上游隧道。 |
| 嵌套 Agent | 子进程通过会话标记、签名握手和进程祖先检查复用父代理。新增直连端点还要与当前供应商配置匹配。握手失败会拒绝启动。 |

**第四步，持续监看。** [守护逻辑](Route/egress.py)目标每 0.5 秒复查一次，实际响应受控制器超时影响。失联或规则、节点不符时，守护进程会断开代理跟踪的连接，向受管主进程发送 `SIGSTOP`。原策略恢复并通过复查后发送 `SIGCONT`。它不会逐个暂停整棵子进程树，已断开的请求也可能需要重试。更换联动配置或关闭联动后请重新启动会话，已有进程的沙箱不会动态卸载。

> **保护边界**　只覆盖经相应启动器新开的受管进程。它无法追溯接管旧终端、外部守护程序或其他应用，也不提供完整的恶意代码隔离。回环服务、已有进程间通信和检查间隔都需要纳入你的信任判断。

## 两台 Mac 与 iPhone

1. 两台 Mac 都安装 Rex Projects，按首次启动提示准备终端服务。在「主机与配对」为每台机器取不同的名称，开启 Tailscale，用同一账号登录。默认仅本人账号可连接，请核对面板显示的访问范围。
2. 如提示未启用 HTTPS，在 [Tailscale DNS 设置](https://login.tailscale.com/admin/dns)确认 MagicDNS 和 HTTPS Certificates 已开启，再次点击「开启并登录」。等待证书签发后复制面板生成的 HTTPS 地址。
3. 另一台 Mac 在「添加远程 Mac」填写主机名和该地址。需要双向访问就两边各添加一次。不要填网关 IP。iPhone 上的 Rex 可用同一账号扫描二维码，二维码只包含地址。手机展示 Rex 会话列表，桌面侧栏保留在 Mac 上。

远程连接用 Rex 的 `cp` 读取对方项目清单，包含名称、绝对路径和隐藏项。终端通过 `forward` 转发远端 Unix 套接字。只连接自己的可信主机。远端清单不可读时只能展示现有会话。项目增删、Worktree 和 CLI 安装在对应 Mac 完成。双机及手机实连需在你的 Tailnet 上验证。

## 数据、迁移和排查

「通用 → 打开数据目录」指向 `~/Library/Application Support/Rex Projects/`。

| 位置 | 内容 |
| --- | --- |
| `Server/Rex Server.app` | 首次按需安装的终端服务。与应用分开存放，更新应用时保留。 |
| `catalog.json` | 项目路径、显示名、Worktree 与隐藏项 |
| `Route/` | 路由、供应商、API 密钥与控制器凭据。敏感文件按当前用户可读写的本地文件保存，并非钥匙串加密。 |
| `RouteState/`、`Backups/` | 出口守护记录、迁移前备份。备份可能包含密钥，请勿上传。 |
| `~/Library/Caches/Rex Projects/claude/`、UserDefaults | Claude 额度缓存，以及独立保存的语言、外观和偏好 |

首次使用会检查旧 AI Route 的 `~/.config/ai-route` 和 `~/.cache/ai-route`，迁移前先备份并为旧路径保留兼容链接。发现两套独立数据或意外链接时会停止，避免覆盖。不要同时启用新旧登录项。卸载前关闭「登录时启动」，如需断开远程访问也请关闭内置 Tailscale。

- **简码没生效**　先在应用中新开项目终端。旧 shell 和外部终端不会被改写。安装在 `~/Applications` 时可选用 `zsh install-shortcuts.sh` 给外部终端添加 `cx`、`xr`、`xl`。迁移旧 AI Route 链接可先运行 `zsh link-commands.sh` 预览，确认后加 `--apply`。
- **提示找不到 Server**　在「设置 → 通用」安装终端服务。首次安装需要访问官方镜像。校验失败时应用会停止安装，请检查网络、可用空间和应用版本。
- **连接暂停**　先检查规则模式、策略组最终节点、代理端口和认证。恢复原链或确认新配置后重开会话。请勿在 Issue 上传凭据、完整配置或真实对话。

## 构建与发布

需要 Xcode 26 或包含 Swift 6.2+ 的兼容工具链、支持 2024 edition 的 Rust/Cargo、Git 和 Python 3。准备脚本按当前架构下载并校验独立 Python 3.12 和 Maple Mono。首次编译还会获取固定版本的 GhosttyKit 和 Cargo 依赖。

```sh
git clone https://github.com/ZQiannnn/rex-projects.git
cd rex-projects
bash .github/prepare-macos.sh
source .build/deps/paths.env
export REX_SIGN_IDENTITY=-
./build.sh install
open "$HOME/Applications/Rex Projects.app"
```

仅构建可运行 `./build.sh`，产物位于 `.build/`。需要固定本地签名时，取消 `REX_SIGN_IDENTITY`，运行一次 `zsh signing.sh init`。它会在登录钥匙串创建本地签名身份。自用构建可在有权使用本机 Server 的前提下设置 `REX_EMBED_SERVER=1`，脚本校验原厂签名。公开工作流禁用此选项。

```sh
./test.sh
cargo test --manifest-path Bridge/Cargo.toml --locked --release
zsh Tests/bundle.zsh
zsh Tests/server-install.zsh
(cd Route && python3 -B -m unittest discover)
./test.sh --rex
python3 -B Tests/pi_sync.py ".build/Rex Projects.app"
```

最后两项分别需要本机 Rex Server 和 Pi。集成测试使用独立测试套接字、临时目录与模拟模型接口。部分测试需要 macOS 允许本地监听、进程查询和 `sandbox-exec`。

[Release 工作流](.github/workflows/release.yml)仅由版本标签触发，格式为 `v主版本.次版本.修订号`。普通推送不会发版。两个架构在各自的 [GitHub macOS 运行器](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)上以 Release 模式编译 Swift 和 Rust，检查应用签名、架构及运行环境，分别打包 DMG。两边都通过后再创建 GitHub Release，附上两份 DMG 和 `SHA256SUMS`。

## 许可证

原创代码采用 [MIT](LICENSE)。[第三方声明](THIRD_PARTY.md)列出依赖及各自许可。Rex Projects 与 Rex 官方独立，第三方软件、服务和商标仍归各自权利人所有。
