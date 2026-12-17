# Rex Projects

这是 macOS 原生项目。用户提出的改动只应用到指定范围。先看相关实现和工作区已有 diff，再说明准备改什么。沿用所在区域的交互和视觉风格，局部调整不要批量修改共享组件。保留其他未提交的工作。

## 工程边界

- `Sources/` 是 SwiftUI 和 AppKit 客户端。`Bridge/` 连接 Ghostty 与 Rex Server。终端进程由 Server 持有。用独立服务和临时目录测试，避免向用户正在使用的会话发送输入或重启服务。
- `Route/` 和 `Shell/` 负责路由、保护策略和启动入口。保留用户配置，不把本机路径、代理地址或密钥写入项目。诊断输出和示例截图需脱敏。
- 界面文案通过 `L(...)` 和 `Assets/en.lproj/Localizable.strings` 本地化。用户操作说明见 `README.md` 和 `README.en.md`。具体功能行为由实现和回归测试记录。本文件只在长期协作约定或工程流程改变时更新。

## 验证与交付

- 按改动选择验证。基础检查用 `git diff --check` 和 `./test.sh`。终端集成用 `./test.sh --rex`，包含基础测试。界面改动还要实际操作相关控件，检查相邻区域是否受影响。
- Route 测试用 `python3.12 -m unittest discover -s Route`，Bridge 测试用 `cargo test --manifest-path Bridge/Cargo.toml --locked --release`。
- 本机开发使用 `./dev.sh` 构建并切换已有安装。切换前留意未保存的设置，切换后核对运行版本和原有会话。更新流程用 `./test-update.sh` 在隔离副本验证。本地开发与模拟更新无需发布标签。
- 仅在明确要求发布时通过 GitHub Actions 发版。先核对目标提交的 `.github/workflows/release.yml` 和最新正式 Release。默认只递增一个补丁版本。当前流程推送 `vX.Y.Z-build.N` 触发，重试只递增 N，正式标签由工作流创建。核对发布提交、两种架构的 DMG 和校验文件。
- 交付说明区分已修改、已验证、已安装和已发布，说明未验证的部分。
