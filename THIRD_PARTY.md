# Third-party components

The [MIT license](LICENSE) applies to the original Rex Projects code. Each dependency and external tool retains its own terms and trademarks.

- [Rex](https://www.superlogical.com/rex/download) provides the terminal server and CLI. This is an independent client. Public builds do not redistribute Rex Server or the official desktop app. The optional first-run installer downloads the vendor’s pinned macOS image directly to the user’s Mac, verifies the image hash and vendor signature, and installs the server component only.
- [Tailscale tsnet](https://github.com/tailscale/tailscale/tree/main/tsnet) provides the embedded network node. Go dependencies are pinned in Tailnet/go.mod and Tailnet/go.sum. See Licenses/Go for notices.
- [Ghostty](https://github.com/ghostty-org/ghostty), [libghostty-spm](https://github.com/Lakr233/libghostty-spm) and [DisplayLink](https://github.com/Lakr233/DisplayLink) provide rendering and display integration. See the notices in Contents/Resources/Licenses.
- [rex-client](https://docs.rs/rex-client/0.2.1/rex_client/) and other Rust dependencies are pinned in Bridge/Cargo.lock. Their license files are copied to Licenses/Rust.
- [Maple Mono NF CN](https://github.com/subframe7536/maple-font) is distributed under the SIL Open Font License. See Licenses/MapleMono.txt.
- [Python Build Standalone](https://github.com/astral-sh/python-build-standalone) supplies a private CPython runtime. See Runtime/lib/python3.12/LICENSE.txt for license terms.
- Claude Code, Codex and Pi are optional external programs. Their software, accounts, subscriptions and API access are not included.
