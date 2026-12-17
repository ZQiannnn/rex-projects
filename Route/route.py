#!/usr/bin/env python3
"""Local routing preferences and quota snapshots. Never reads OAuth tokens."""
import argparse
import datetime as dt
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True  # This backend runs from a signed application bundle.
import tempfile
import time
from urllib.parse import urlsplit
import uuid

import storage

ROOT = storage.HOME
CONFIG = storage.config(ROOT) / "config.json"
CACHE = storage.cache(ROOT)
DEFAULTS = {"pi": "local", "claude": "auto", "codex": "auto", "threshold": 5, "max_age": 900,
            "selected_providers": {"claude": "chat", "codex": "chat"}}
LABELS = {"auto": "自动", "native": "原生", "chat": "chat"}


def read_json(path, default=None):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return default


def write_json(path, value):
    write_private(path, json.dumps(value, ensure_ascii=False) + "\n")


def write_private(path, value):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, name = tempfile.mkstemp(dir=path.parent, prefix=".tmp-")
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(value)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def settings():
    saved = read_json(CONFIG, {})
    result = dict(DEFAULTS)
    result["selected_providers"] = dict(DEFAULTS["selected_providers"])
    if isinstance(saved, dict):
        selected = saved.get("selected_providers", {})
        if isinstance(selected, dict):
            for agent in ("claude", "codex"):
                if isinstance(selected.get(agent), str):
                    result["selected_providers"][agent] = selected[agent]
        pi = saved.get("pi", "local")
        if pi in ("codex", "claude"):
            # Migrate the old "follow client" choice to a stable provider id.
            pi = "provider:" + result["selected_providers"][pi]
        if isinstance(pi, str) and pi.startswith("provider:"):
            result["pi"] = pi
        for agent in ("claude", "codex"):
            if saved.get(agent) in LABELS:
                result[agent] = saved[agent]
        for key in ("threshold", "max_age"):
            value = saved.get(key)
            if isinstance(value, (int, float)) and math.isfinite(value) and value >= 0:
                result[key] = value
    return result


def providers_path():
    return storage.config(ROOT) / "providers.json"


def key_path(provider_id):
    if not isinstance(provider_id, str) or not re.fullmatch(r"[a-z][a-z0-9_]{0,63}", provider_id):
        raise ValueError("供应商 ID 无效")
    return storage.config(ROOT) / "keys" / (provider_id + ".key")


def init_providers():
    path = providers_path()
    if not path.exists():
        write_json(path, {"version": 1, "providers": []})


def providers():
    init_providers()
    data = read_json(providers_path())
    if not isinstance(data, dict) or not isinstance(data.get("providers"), list):
        raise ValueError("供应商配置无法读取，请检查 providers.json")
    return data["providers"]


def public_provider(row):
    # Strict allowlist: status/UI/CLI output must never include key contents.
    result = {key: row.get(key, "") for key in ("id", "name", "claude_url", "codex_url", "claude_model", "codex_model", "claude_auth")}
    result["bypass_proxy"] = row.get("bypass_proxy") is True
    path = key_path(row["id"])
    result["has_key"] = path.is_file() and path.stat().st_size > 0
    return result


def provider_list():
    config = settings()
    selected = dict(config["selected_providers"])
    if config["pi"] != "local":
        selected["pi"] = config["pi"].removeprefix("provider:")
    return {"providers": [public_provider(row) for row in providers()], "selected_providers": selected}


def checked_text(value, label, limit=200):
    if not isinstance(value, str) or len(value) > limit or any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise ValueError(label + "格式无效")
    return value.strip()


def checked_url(value, label):
    value = checked_text(value, label, 2048).rstrip("/")
    if not value:
        return ""
    parsed = urlsplit(value)
    try:
        parsed.port
    except ValueError:
        raise ValueError(label + "端口无效") from None
    if parsed.scheme not in ("http", "https") or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment or any(c.isspace() for c in value):
        raise ValueError(label + "需为 http(s) 地址，不含账号、密码、查询参数或片段")
    return value


def save_provider(data):
    if not isinstance(data, dict):
        raise ValueError("供应商设置需为 JSON 对象")
    rows = providers()
    provider_id = data.get("id") or "p_" + uuid.uuid4().hex[:12]
    key_file = key_path(provider_id)
    old = next((row for row in rows if row["id"] == provider_id), None)
    name = checked_text(data.get("name", ""), "名称", 80)
    if not name:
        raise ValueError("请填写供应商名称")
    if any(row["name"].casefold() == name.casefold() and row["id"] != provider_id for row in rows):
        raise ValueError("供应商名称已存在")
    row = {"id": provider_id, "name": name}
    for agent in ("claude", "codex"):
        row[agent + "_url"] = checked_url(data.get(agent + "_url", ""), agent + " 地址")
        row[agent + "_model"] = checked_text(data.get(agent + "_model", ""), agent + " 模型")
    if not row["claude_url"] and not row["codex_url"]:
        raise ValueError("至少填写一个接口地址")
    auth = data.get("claude_auth", "api_key")
    if auth not in ("api_key", "bearer"):
        raise ValueError("Claude 认证方式无效")
    row.update(claude_auth=auth, bypass_proxy=data.get("bypass_proxy") is True)
    config = settings()
    for agent, selected in config["selected_providers"].items():
        if old and selected == provider_id and not row[agent + "_url"]:
            raise ValueError("请先给 " + agent + " 选择其他供应商，再清空其接口地址")
    key = checked_text(data.get("api_key", ""), "API Key", 16384)
    if not key and not (key_file.is_file() and key_file.stat().st_size):
        raise ValueError("请填写 API Key")
    # All validation happens before either file changes. A blank key preserves it.
    if key:
        write_private(key_file, key)
    rows = [row if item["id"] == provider_id else item for item in rows]
    if old is None:
        rows.append(row)
    write_json(providers_path(), {"version": 1, "providers": rows})
    return public_provider(row)


def provider_urls(row, agent):
    sources = ("codex", "claude") if agent == "pi" else (agent,)
    return {source: checked_url(row[source + "_url"], "网关地址")
            for source in sources if row.get(source + "_url")}


def select_provider(agent, provider_id):
    row = next((row for row in providers() if row["id"] == provider_id), None)
    if row is None or not provider_urls(row, agent):
        raise ValueError("该供应商未配置 " + agent + " 接口")
    if not public_provider(row)["has_key"]:
        raise ValueError("请先为该供应商保存 API Key")
    config = settings()
    if agent == "pi":
        config["pi"] = "provider:" + provider_id
    else:
        config["selected_providers"][agent] = provider_id
    write_json(CONFIG, config)
    return provider_list()


def delete_provider(provider_id):
    config = settings()
    if config["pi"] == "provider:" + provider_id:
        raise ValueError("请先为 Pi 选择其他供应商或切回原有配置")
    if provider_id in config["selected_providers"].values():
        raise ValueError("供应商正在使用，请先在菜单中为 Claude / Codex 选择其他供应商")
    rows = providers()
    if not any(row["id"] == provider_id for row in rows):
        raise ValueError("供应商不存在")
    write_json(providers_path(), {"version": 1, "providers": [row for row in rows if row["id"] != provider_id]})
    key_path(provider_id).unlink(missing_ok=True)
    return provider_list()


def selected_provider(agent, config=None):
    config = config or settings()
    provider_id = config["pi"].removeprefix("provider:") if agent == "pi" else config["selected_providers"][agent]
    row = next((row for row in providers() if row["id"] == provider_id), None)
    if row is None or not provider_urls(row, agent):
        raise ValueError("请在菜单栏为 " + agent + " 选择已配置接口的供应商")
    return row


def api_launch(agent, args, *, row=None):
    if row is None:
        row = selected_provider(agent)
    try:
        key = key_path(row["id"]).read_text().strip()
    except OSError:
        key = ""
    if not key:
        raise ValueError("供应商尚未保存 API Key，请打开供应商设置")
    url = checked_url(row[agent + "_url"], "网关地址")
    env = dict(os.environ, PATH="/usr/local/bin:/opt/homebrew/bin:" + os.environ.get("PATH", "/usr/bin:/bin"))
    env["AI_ROUTE_PROVIDER"] = row["id"]
    if row.get("bypass_proxy"):
        host = urlsplit(url).hostname
        for variable in ("NO_PROXY", "no_proxy"):
            env[variable] = ",".join(filter(None, [env.get(variable), host]))
    command = [native_binary(agent)]
    model = row.get(agent + "_model")
    if agent == "claude":
        for variable in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
                         "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"):
            env.pop(variable, None)
        env.update(CLAUDE_CODE_MAX_OUTPUT_TOKENS="32000", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",
                   ANTHROPIC_BASE_URL=url, DISABLE_TELEMETRY="1", DISABLE_ERROR_REPORTING="1", CLAUDE_CODE_ENABLE_TELEMETRY="0")
        env["ANTHROPIC_AUTH_TOKEN" if row.get("claude_auth") == "bearer" else "ANTHROPIC_API_KEY"] = key
        if model:
            command += ["--model", model]
    else:
        env["AI_ROUTE_API_KEY"] = key
        provider_id = "ai_route_" + row["id"]
        # An isolated per-launch provider table; no key in argv or config.toml.
        table = "{ " + ", ".join(k + " = " + json.dumps(v, ensure_ascii=False) for k, v in {
            "name": row["name"], "base_url": url, "env_key": "AI_ROUTE_API_KEY", "wire_api": "responses", "requires_openai_auth": False}.items()) + " }"
        command += ["-c", "model_providers." + provider_id + "=" + table, "-c", "model_provider=" + json.dumps(provider_id)]
        if model:
            command += ["-c", "model=" + json.dumps(model), "-c", "review_model=" + json.dumps(model)]
    return command + list(args), env


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def native_binary(agent):
    # Bypass shell launchers (notably ezsh/bin/codex), which may call us again.
    for path in (Path('/usr/local/bin') / agent, Path('/opt/homebrew/bin') / agent, ROOT / '.local/bin' / agent, Path('/usr/bin') / agent):
        if path.is_file() and os.access(path, os.X_OK):
            return str(path)
    raise FileNotFoundError(f'Native {agent} executable not found')


def window(name, used, reset):
    if not number(used) or not number(reset) or used < 0:
        return None
    return {"name": name, "remaining": max(0, 100 - used), "resets_at": reset}


def claude_account():
    # This is public account metadata, not the keychain or .credentials.json.
    data = read_json(ROOT / ".claude.json", {})
    account = data.get("oauthAccount", {}) if isinstance(data, dict) else {}
    identity = account.get("accountUuid")
    if not identity:
        return None
    return hashlib.sha256(str(identity).encode()).hexdigest()


def record_claude(data, now=None):
    now = time.time() if now is None else now
    if any(os.environ.get(key) for key in ("ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "AI_ROUTE_PROVIDER")):
        return []
    rates = data.get("rate_limits") or {}
    windows = []
    for key, label in (("five_hour", "5h"), ("seven_day", "7d")):
        item = rates.get(key) or {}
        value = window(label, item.get("used_percentage"), item.get("resets_at"))
        if value and value["resets_at"] > now:
            windows.append(value)
    if not windows:
        return []
    account = claude_account()
    session = data.get("session_id")
    if not account or not session:
        return windows
    signature = hashlib.sha256(json.dumps({
        "windows": windows,
        "api_ms": (data.get("cost") or {}).get("total_api_duration_ms"),
        "input": (data.get("context_window") or {}).get("total_input_tokens"),
        "output": (data.get("context_window") or {}).get("total_output_tokens"),
    }, sort_keys=True).encode()).hexdigest()
    path = CACHE / "claude" / (hashlib.sha256(str(session).encode()).hexdigest() + ".json")
    previous = read_json(path, {})
    # Idle redraws must not make an old response look like a fresh reading.
    if previous.get("signature") == signature and previous.get("account") == account:
        return windows
    write_json(path, {"account": account, "signature": signature, "updated_at": now, "windows": windows})
    return windows


def claude_user_settings():
    path = ROOT / ".claude/settings.json"
    return read_json(path) if path.exists() else {}


def claude_session_args(args):
    # Only override the interactive session. Explicit sources and project commands
    # must stay under Claude's own settings precedence and workspace trust checks.
    if os.environ.get("CLAUDE_CONFIG_DIR") or os.environ.get("CLAUDE_CODE_SIMPLE"):
        return args
    if any(arg.split("=", 1)[0] in ("--settings", "--setting-sources", "--bare", "--print", "-p",
                                   "--version", "-v", "--help", "-h", "--bg") for arg in args):
        return args
    if args and args[0] in ("auth", "mcp", "plugin", "plugins", "doctor", "install", "update", "upgrade",
                            "agents", "attach", "auto-mode", "gateway", "import", "logs", "purge", "respawn",
                            "rm", "setup-token", "stop", "kill", "ultrareview", "accept-program"):
        return args
    cwd = Path.cwd()
    for parent in (cwd, *cwd.parents):
        for name in ("settings.local.json", "settings.json"):
            path = parent / ".claude" / name
            if path == ROOT / ".claude/settings.json" or not path.is_file():
                continue
            project = read_json(path)
            if not isinstance(project, dict) or "statusLine" in project:
                return args
    user = claude_user_settings()
    if not isinstance(user, dict):
        return args
    token = "default"
    if "statusLine" in user:
        line = user["statusLine"]
        if not isinstance(line, dict) or line.get("type") != "command":
            return args
        command = line.get("command")
        if not isinstance(command, str) or not command.strip() or "session-statusline" in command:
            return args
        # Keep the user's command (which may contain secrets) out of Claude's argv.
        token = hashlib.sha256(command.encode()).hexdigest()
    callback = shlex.join([sys.executable, "-E", "-s", "-B", str(Path(__file__).resolve()),
                           "session-statusline", token])
    override = {"statusLine": {"type": "command", "command": callback}}
    return ["--settings", json.dumps(override), *args]


def session_statusline(token):
    raw = sys.stdin.buffer.read()
    windows = []
    model = "Claude"
    try:
        data = json.loads(raw)
        model = (data.get("model") or {}).get("display_name") or model
        windows = record_claude(data)
    except (OSError, ValueError, TypeError, AttributeError):
        # Even a failed quota write must not silence the user's status line.
        pass
    if token != "default":
        user = claude_user_settings()
        line = user.get("statusLine") if isinstance(user, dict) else None
        command = line.get("command") if isinstance(line, dict) else None
        if isinstance(command, str) and hashlib.sha256(command.encode()).hexdigest() == token:
            return subprocess.run(["/bin/bash", "-c", command], input=raw).returncode
    parts = [str(model)]
    for w in windows:
        remaining = f"{w['remaining']:g}%"
        label = "剩余 " + remaining if os.environ.get("LANG", "").startswith("zh") else remaining + " left"
        parts.append(f"{w['name']} {label}")
    print(" · ".join(parts))
    return 0


def claude_snapshot():
    account = claude_account()
    if not account:
        return {}
    records = []
    for path in (CACHE / "claude").glob("*.json"):
        value = read_json(path, {})
        if isinstance(value, dict) and value.get("account") == account and number(value.get("updated_at")):
            records.append(value)
    return max(records, key=lambda row: row["updated_at"], default={})


def parse_time(value):
    try:
        return dt.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except (AttributeError, TypeError, ValueError):
        return 0


def codex_snapshot():
    # Read only quota events already written by the official client.
    paths = sorted((ROOT / ".codex/sessions").glob("*/*/*/*.jsonl"), key=lambda p: p.stat().st_mtime, reverse=True)[:8]
    try:
        auth_changed = (ROOT / ".codex/auth.json").stat().st_mtime
    except OSError:
        auth_changed = 0
    latest = {}
    for path in paths:
        try:
            with path.open("rb") as stream:
                stream.seek(max(0, path.stat().st_size - 2_000_000))
                lines = stream.read().splitlines()
        except OSError:
            continue
        for line in reversed(lines):
            if b'"token_count"' not in line or b'"rate_limits"' not in line:
                continue
            try:
                record = json.loads(line)
            except ValueError:
                continue
            payload = record.get("payload") or {}
            if record.get("type") != "event_msg" or payload.get("type") != "token_count":
                continue
            rates = payload.get("rate_limits") or {}
            if not isinstance(rates, dict) or rates.get("limit_id") not in (None, "codex"):
                continue
            updated = parse_time(record.get("timestamp"))
            if updated < auth_changed:
                break
            if updated <= latest.get("updated_at", 0):
                break
            windows = []
            for key in ("primary", "secondary"):
                item = rates.get(key) or {}
                minutes = item.get("window_minutes")
                label = {300: "5h", 10080: "7d"}.get(minutes, f"{minutes}m" if minutes else key)
                value = window(label, item.get("used_percent"), item.get("resets_at"))
                if value:
                    windows.append(value)
            if windows:
                latest = {"updated_at": updated, "windows": windows}
            break
    return latest


def quota(agent, config=None, now=None):
    config = config or settings()
    now = time.time() if now is None else now
    snapshot = claude_snapshot() if agent == "claude" else codex_snapshot()
    updated = snapshot.get("updated_at", 0)
    windows = [w for w in snapshot.get("windows", []) if isinstance(w, dict) and number(w.get("remaining")) and number(w.get("resets_at")) and w["resets_at"] > now]
    fresh = bool(windows) and number(updated) and 0 <= now - updated <= config["max_age"]
    return {"updated_at": updated, "windows": windows, "fresh": fresh}


def choose(mode, data, threshold):
    if mode != "auto":
        return mode, "手动选择"
    if not data["fresh"]:
        return "native", "额度缓存缺失或过期"
    if any(w["remaining"] <= threshold for w in data["windows"]):
        return "chat", f"剩余额度 ≤ {threshold:g}%"
    return "native", "订阅额度正常"


def native_auth(agent):
    try:
        binary = native_binary(agent)
        args = [binary, "auth", "status"] if agent == "claude" else [binary, "login", "status"]
        environment = dict(os.environ, PATH='/usr/local/bin:/opt/homebrew/bin:' + os.environ.get('PATH', '/usr/bin:/bin'))
        import egress
        if egress.policy().get("backend") == "clearpath":
            # Login status is a local check and should never need the network.
            args = ["/usr/bin/sandbox-exec", "-p", '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))', *args]
        result = subprocess.run(args, capture_output=True, text=True, timeout=8, env=environment)
        if agent == "claude":
            data = json.loads(result.stdout)
            if data.get("loggedIn") is False:
                return False, "订阅未登录"
            if data.get("loggedIn") is True and data.get("authMethod") == "claude.ai":
                return True, "订阅已登录"
            if data.get("loggedIn") is True:
                return False, "当前不是 Claude 订阅认证"
        else:
            message = (result.stdout + result.stderr).lower()
            if result.returncode == 0 and "logged in using chatgpt" in message:
                return True, "订阅已登录"
            if "api key configured" in message or "using an api key" in message or "using api key" in message:
                return False, "当前是 API Key 认证，未登录 ChatGPT 订阅"
            if result.returncode == 1 and "not logged in" in message:
                return False, "订阅未登录"
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return None, "无法确认登录状态"


def decision(agent, config, data, threshold):
    route, reason = choose(config[agent], data, threshold)
    if config[agent] == "auto":
        signed_in, auth_reason = native_auth(agent)
        if signed_in is False:
            return "chat", auth_reason
        if signed_in is None:
            return "native", auth_reason
    return route, reason


def summary():
    config = settings()
    available = provider_list()["providers"]
    agents = {}
    for agent in ("claude", "codex"):
        data = quota(agent, config)
        route, reason = decision(agent, config, data, config["threshold"])
        provider_id = config["selected_providers"][agent]
        provider = next((row for row in available if row["id"] == provider_id), {})
        agents[agent] = dict(data, mode=config[agent], route=route, reason=reason,
                             provider_id=provider_id, provider_name=provider.get("name", "未配置 API"),
                             provider_missing=not provider)
    return {"agents": agents, "pi": config["pi"], "providers": available, "threshold": config["threshold"], "max_age": config["max_age"]}


def decide(agent):
    config = settings()
    data = quota(agent, config) if config[agent] == "auto" else {"fresh": False, "windows": []}
    threshold = config["threshold"]
    try:
        value = float(os.environ.get("CC_SUB_MIN", threshold))
        if math.isfinite(value) and 0 <= value <= 100:
            threshold = value
    except ValueError:
        pass
    route, reason = decision(agent, config, data, threshold)
    if route == "chat":
        rows = providers()
        destination = next((row["name"] for row in rows if row["id"] == config["selected_providers"][agent]), "未配置 API")
    else:
        destination = "原生 " + ("Claude" if agent == "claude" else "Codex")
    print(f"[{agent}] {reason} → {destination}", file=sys.stderr)
    return 0 if route == "chat" else 1


def render_quota_line():
    if os.environ.get("AI_ROUTE_PROVIDER") == "chat":
        print("chat · API")
        return
    current = quota("claude")
    if current["windows"]:
        parts = []
        for w in current["windows"]:
            used = min(100, max(0, 100 - w["remaining"]))
            filled = int(used / 10)
            color = "31" if used >= 95 else "33" if used >= 80 else "32"
            bar = "█" * filled + "░" * (10 - filled)
            parts.append(f"{w['name']} \033[{color}m{bar}\033[0m 剩余 {w['remaining']:g}%")
        print("额度 · " + " │ ".join(parts) + ("" if current["fresh"] else " · 缓存已过期"))
    else:
        print("额度 · 等待原生会话首次响应")


def render_statusline():
    try:
        raw = sys.stdin.read()
        data = json.loads(raw)
    except ValueError:
        return
    if not isinstance(data, dict):
        return
    try:
        record_claude(data)
    except (OSError, ValueError, TypeError):
        pass
    base = ROOT / ".claude/plugins/cache/claude-hud/claude-hud"
    versions = sorted(base.glob("*/src/index.ts"), key=lambda p: tuple(int(n) for n in re.findall(r"\d+", p.parents[1].name)))
    bun = ROOT / ".bun/bin/bun"
    # Refuse to invoke a HUD configured to read credentials for usage polling.
    hud_config = read_json(ROOT / ".claude/plugins/claude-hud/config.json", {})
    safe_hud = hud_config.get("display", {}).get("showUsage") is False
    rendered = False
    if versions and bun.exists() and safe_hud:
        try:
            result = subprocess.run([str(bun), str(versions[-1])], input=raw, capture_output=True, text=True, timeout=4)
            if result.returncode == 0 and result.stdout.strip():
                print(result.stdout.rstrip())
                rendered = True
        except (OSError, subprocess.TimeoutExpired):
            pass
    if not rendered:
        print((data.get("model") or {}).get("display_name", "Claude"))
    render_quota_line()


def local_pi_direct_urls():
    """Intersect Pi's configured base URLs with explicit Rex direct rules."""
    import clearpath_gate
    directory = Path(os.getenv("PI_CODING_AGENT_DIR") or Path.home() / ".pi/agent")
    models = read_json(directory / "models.json", {})
    entries = models.get("providers") if isinstance(models, dict) else None
    if not isinstance(entries, dict):
        return ()
    bases = {item["baseUrl"].strip().rstrip("/") for item in entries.values()
             if isinstance(item, dict) and isinstance(item.get("baseUrl"), str)}
    if not bases:
        return ()
    # Match the full URL before translating to CONNECT host/port. A second
    # provider requiring the proxy on the same origin must not be overridden.
    rules = read_json(providers_path(), {})
    rows = rules.get("providers") if isinstance(rules, dict) else None
    if not isinstance(rows, list):
        return ()
    direct, proxied = {}, set()
    for row in rows:
        if not isinstance(row, dict):
            continue
        for field in ("codex_url", "claude_url"):
            try:
                url = checked_url(row.get(field, ""), field)
                if not url:
                    continue
                origin, = clearpath_gate.direct_endpoints((url,))
            except ValueError:
                continue
            if row.get("bypass_proxy") is not True:
                proxied.add(origin)
            elif url in bases:
                direct[url] = origin
    return tuple(sorted(url for url, origin in direct.items() if origin not in proxied))


def launch_pi(args):
    import egress
    try:
        binary = native_binary("pi")
    except FileNotFoundError:
        raise ValueError("Pi is not installed. Install the local Pi CLI and Node.js first.") from None
    env = dict(os.environ, PATH="/usr/local/bin:/opt/homebrew/bin:" + os.environ.get("PATH", os.defpath))
    env.pop("REX_PI_KEY", None)
    env.pop("REX_PI_PROVIDER", None)
    config = settings()
    if args and args[0] in ("--version", "-v", "--help", "-h"):
        os.execve(binary, [binary, *args], env)
    env["NODE_USE_ENV_PROXY"] = "1"
    # Node 22 prints this experimental notice over Pi's interactive prompt.
    # Keep the proxy enabled and leave all other Node diagnostics alone.
    quiet = "--disable-warning=UNDICI-EHPA"
    options = env.get("NODE_OPTIONS", "")
    if quiet not in options.split():
        env["NODE_OPTIONS"] = f"{options} {quiet}".strip()
    if args and args[0] in ("install","remove","uninstall","update","list","config","auth","mcp"):
        egress.launch(binary, args, agent="pi", env=env)
        return
    if config["pi"] == "local":
        extension = str(Path(__file__).with_name("pi-provider.mjs"))
        egress.launch(binary, ["-e", extension, *args], agent="pi", env=env,
                      bypass_url=local_pi_direct_urls() or None)
        return
    row = selected_provider("pi", config)
    urls = provider_urls(row, "pi")
    key = key_path(row["id"]).read_text().strip()
    if not key:
        raise ValueError("请先为该供应商保存 API Key")
    env["REX_PI_KEY"] = key
    env["REX_PI_PROVIDER"] = json.dumps([{
        "source": source, "name": row["name"], "id": "rex-" + source + "-" + row["id"],
        "url": url, "model": row.get(source + "_model", ""),
        "bearer": row.get("claude_auth") == "bearer",
    } for source, url in urls.items()])
    bypass = tuple(urls.values()) if row.get("bypass_proxy") else None
    if bypass:
        hosts = list(dict.fromkeys(urlsplit(url).hostname for url in bypass))
        for var in ("NO_PROXY", "no_proxy"):
            env[var] = ",".join(filter(None, [env.get(var), *hosts]))
    runner = str(Path(__file__).with_name("pi_launch.py"))
    egress.launch(sys.executable, ["-I", "-B", runner, binary, *args], agent="pi",
                  env=env, bypass_url=bypass)


def main():
    if sys.argv[1:2] == ["run-pi"]:
        launch_pi(sys.argv[2:])
        return 0
    if sys.argv[1:2] == ["egress"]:
        script = Path(__file__).resolve().with_name("egress.py")
        os.execv(sys.executable, [sys.executable, "-E", "-s", "-B", str(script), *sys.argv[2:]])
    if sys.argv[1:2] in (["native-claude"], ["native-codex"]):
        agent = sys.argv[1].split("-")[1]
        import egress
        try:
            args = claude_session_args(sys.argv[2:]) if agent == "claude" else sys.argv[2:]
            egress.launch(native_binary(agent), args, agent=agent)
        except (OSError, ValueError, KeyError) as exc:
            print(f"[{agent} 出口保护] 无法启动：{exc}", file=sys.stderr)
            return 2
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("status")
    sub.add_parser("statusline")
    sub.add_parser("record-claude")
    sub.add_parser("quota-line")
    sub.add_parser("hud-usage")
    provider = sub.add_parser("providers")
    actions = provider.add_subparsers(dest="operation", required=True)
    for operation in ("list", "init", "save"):
        actions.add_parser(operation)
    remove = actions.add_parser("delete")
    remove.add_argument("id")
    select = actions.add_parser("select")
    select.add_argument("agent", choices=("claude", "codex", "pi"))
    select.add_argument("id")
    launch = sub.add_parser("run-api")
    launch.add_argument("agent", choices=("claude", "codex"))
    launch.add_argument("args", nargs=argparse.REMAINDER)
    change = sub.add_parser("set")
    change.add_argument("agent", choices=("claude", "codex", "pi"))
    change.add_argument("mode")
    decision = sub.add_parser("decide")
    decision.add_argument("agent", choices=("claude", "codex"))
    args = parser.parse_args()
    if args.action == "providers":
        if args.operation == "save":
            result = save_provider(json.load(sys.stdin))
        elif args.operation == "delete":
            result = delete_provider(args.id)
        elif args.operation == "select":
            result = select_provider(args.agent, args.id)
        else:
            result = provider_list()
        print(json.dumps(result, ensure_ascii=False))
    elif args.action == "run-api":
        forwarded = args.args[1:] if args.args[:1] == ["--"] else args.args
        import egress
        row = selected_provider(args.agent)
        command, environment = api_launch(args.agent, forwarded, row=row)
        bypass = row[args.agent + "_url"] if row.get("bypass_proxy") else None
        egress.launch(command[0], command[1:], agent=args.agent, env=environment, bypass_url=bypass)
    elif args.action == "statusline":
        render_statusline()
    elif args.action == "record-claude":
        try:
            data = json.load(sys.stdin)
            if isinstance(data, dict):
                record_claude(data)
        except (OSError, ValueError, TypeError):
            pass
    elif args.action == "quota-line":
        render_quota_line()
    elif args.action == "hud-usage":
        print(json.dumps(quota("claude")))
    elif args.action == "decide":
        return decide(args.agent)
    elif args.action == "set":
        config = settings()
        if args.agent == "pi" and args.mode.startswith("provider:"):
            select_provider("pi", args.mode.removeprefix("provider:"))
            print(json.dumps(settings(), ensure_ascii=False))
            return 0
        if args.mode not in (("local",) if args.agent == "pi" else LABELS):
            parser.error("Invalid route mode")
        config[args.agent] = args.mode
        write_json(CONFIG, config)
        print(json.dumps(config, ensure_ascii=False))
    else:
        print(json.dumps(summary(), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "session-statusline":
            sys.exit(session_statusline(sys.argv[2]))
        backup = storage.prepare(ROOT)
        if sys.argv[1:] == ["storage"]:
            print(json.dumps({"config": str(storage.config(ROOT)), "state": str(storage.state(ROOT)),
                              "cache": str(CACHE), "backup": str(backup) if backup else None}))
        else:
            sys.exit(main())
    except (ValueError, OSError) as error:
        # Error messages never include stdin, environment values or key contents.
        message = str(error) if isinstance(error, ValueError) else "无法读写本机设置或启动原生客户端"
        print(json.dumps({"error": message}, ensure_ascii=False))
        sys.exit(2)
