<div align="center">
  <img src="docs/images/icon.png" width="98" alt="Rex Projects">
  <h1>Rex Projects</h1>
  <p><strong>Rex 进阶版 · 为 Claude Code 和 Codex 打造的 macOS 项目终端</strong></p>
  <p>简体中文 · <a href="README.en.md">English</a></p>
  <p>macOS 15+ · Apple Silicon / Intel · SwiftUI · Ghostty · MIT</p>
</div>

- **[项目制工作区](#项目与会话)**　侧栏按项目整理终端、Git Worktree 和 Agent 会话。按 ⌘P 搜项目名、分支或任务标题，直接切回正在运行的终端，或在原目录恢复历史对话。
- **[订阅与 API 供应商自动切换](#ai-route)**　像 CC Switch 一样配置多家供应商。优先用官方订阅，额度不足时，新会话自动切到指定的 API 供应商。
- **[订阅 IP 出口保护](#出口保护与沙箱)**　持续检查 Claude Code 和 Codex 访问官方服务的代理节点。发现异常就暂停会话，防止直连暴露公网 IP。
- **[多设备联动](#多设备与-iphone)**　在 Mac 上启动任务，换到另一台 Mac 或 iPhone，接着用同一个终端。

![Rex Projects 首页，按项目展示 Claude、Codex 和 Pi 会话](docs/images/home-zh.png)

[快速开始](#快速开始) · [项目与会话](#项目与会话) · [终端和快捷键](#终端和快捷键) · [AI Route](#ai-route) · [出口保护与沙箱](#出口保护与沙箱) · [多设备与 iPhone](#多设备与-iphone)

## 快速开始

1. **安装 Rex Projects。** 在 macOS 15 或更新系统上，从 [GitHub Releases](https://github.com/ZQiannnn/rex-projects/releases) 下载并打开 DMG，将 Rex Projects 拖入「应用程序」。Apple Silicon 选 `arm64`，Intel 选 `x86_64`。升级时直接替换原应用，无需重新签名。

   **仅首次打开受阻时**，先核对来源和发布页的 `SHA256SUMS`。确认可信后，可在「系统设置 → 隐私与安全性」点「仍要打开」，也可用以下命令清除应用的全部扩展属性（含下载隔离标记）。

   ```sh
   xattr -cr "/Applications/Rex Projects.app"
   ```

2. **首次打开。** Mac 上只需安装 Rex Projects。若提示初始化终端服务，在「设置 → 通用」按提示联网完成即可。
3. **打开第一个项目。** 按 ⌘O 或把文件夹拖进侧栏。点击项目进入登录式 zsh，沿用你的提示符、环境和已有别名。Git 用于发现 Worktree。Ghostty、字体和 AI Route 的专用 Python 已随应用提供。
4. **按需启用 Agent。** 在执行命令的 Mac 安装 Claude Code、Codex 或 Pi，使用原生账号或配置 API 供应商。Pi 还需要 Node.js。按 ⌘, 打开「通用」检查组件、选择语言和设置登录时启动。终端可以独立使用。

> 截图来自应用的实际界面。项目、会话、额度、代理节点和配对信息均为演示数据。

## 项目与会话

昨天让 Codex 改键盘导航，今天只记得项目名？按 **⌘P**，输入 `atlas 键盘`。正在运行的任务可以直接切回，已经结束的对话可以在原目录按 ID 恢复。换到另一台 Mac，也可以连回仍在运行的终端。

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

**订阅额度。** Codex 从近期本地会话日志读取额度。Claude Code 用内置的 `cc`、`fcc` 或 `cr` 启动原生订阅会话即可，无需手动配置 statusLine。首次响应后，Claude Code 提供的 5 小时和 7 天剩余额度会同步到 Rex Projects。刷新只读本地记录。

没有状态栏时，Rex Projects 会在当前会话显示模型和剩余额度。已有用户级自定义状态栏时，保留原来的输出，不改写配置文件。项目单独配置了 statusLine、指定了 `--settings` 或使用自定义 `CLAUDE_CONFIG_DIR` 时，沿用原设置，额度可能不会自动同步。

**管理供应商。** 在「设置 → AI 与出口」里添加供应商。Claude 使用 Messages，Codex 使用 Responses，可以只配一端，也可以共用密钥并分别指定地址与模型。编辑已有项时密钥留空会保留原值。⌘S 保存，⌘[ 返回。选择一家供应商不会自动把模式切到 API。

**Pi 的模型列表。** 选择「Pi 原有配置」或指定一家供应商。指定后，启动器并行请求这家供应商的两个已配置模型端点，过滤常见非对话模型，按 ID 去重。重复的 `claude-*` 优先走 Messages，其他重复项优先走 Responses。一个端点不可用时仍可用另一个。离线或不支持模型发现时可手填模型。用 `/model` 切换。模型仅在进程中注册，不改写 Pi 的 `models.json` 和 `auth.json`。

**Codex 跳过审批。** 在「设置 → AI 与出口」的 Codex 行右侧切换。默认关闭，沿用 Codex 自身配置。勾选后，本机内置启动器对 `cx`、`xr`、`xl` 和按 ID 恢复的交互会话传入 `--ask-for-approval never`。命令在已有权限内可直接执行，权限不够会失败。此选项保留 Codex 自身的沙箱，也不关闭下面的网络限制。显式审批参数、非交互命令、已启动的会话及独立安装的 `codex` 不受此偏好控制。

## 出口保护与沙箱

**让 Claude Code 和 Codex 在整个会话中都通过你信任的代理节点访问官方服务。**

比如你在用 Codex，Clash 自动切到了另一个节点。Rex Projects 检测到变化后会断开受保护的连接，暂停 Codex。原节点恢复并通过检查后，Codex 自动继续。中断的请求可能需要重试。

<p align="center"><img src="docs/images/egress-zh.png" width="610" alt="出口保护窗口中，Clash Verge Rev 已启用，下方列出自动检测到的本机客户端"></p>

1. 在「设置 → AI 与出口 → 管理 Clash 控制器」点「自动检测」并导入客户端。也可以手动填写 Clash 或 Mihomo 的控制器地址和密钥。
2. 点「验证并保存」，再点「验证并切换」，核对节点后确认。
3. 从项目的 **＋** 菜单新开 Claude Code 或 Codex。开启保护前已在运行的会话需要重新启动。

**沙箱防止意外直连。** Rex Projects 在会话启动前检查出口，运行中持续复查。即使代理掉线，macOS 网络沙箱也会阻止受保护的会话及其子进程绕过代理直连官方服务。浏览器和其他独立应用仍按原来的方式联网。

保护依据是 Clash 报告的代理路径和节点。同一节点背后的公网 IP 仍可能变化。

## 多设备与 iPhone

**在 Mac 上启动任务，换一台 Mac 或拿起 iPhone 就能接着用。** 文件和任务留在原来的 Mac 上。保持这台 Mac 联网且不休眠，就能从其他设备连回正在运行的会话。

<p align="center"><img src="docs/images/devices-zh.png" width="690" alt="主机与配对设置中的示例二维码、HTTPS 地址和添加另一台 Mac 的入口"></p>

在运行任务的 Mac 上，打开「设置 → 主机与配对」，点「开启并登录」。所有设备使用同一个 Tailscale 账号。

- **其他 Mac** 在 Rex Projects 的「主机与配对」中填入主机名和原 Mac 显示的 HTTPS 地址，点「添加并连接」。可以依次添加多台 Mac。
- **iPhone** 打开 Rex，选择 **Add Host**，扫描原 Mac 上的二维码，选中要继续的会话。

## 许可证

原创代码采用 [MIT](LICENSE)。[第三方声明](THIRD_PARTY.md)列出依赖及各自许可。Rex Projects 与 Rex 官方独立，第三方软件、服务和商标仍归各自权利人所有。
