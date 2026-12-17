"""Local Clash controller discovery, named profiles and explicit activation."""
import json
import os
from pathlib import Path
import re
import stat
import uuid

import clash
import mihomo_guard as guard
import nikki
import route

HOME = route.ROOT
FILE = route.CONFIG.parent / "controllers.json"
SUPPORT = "Library/Application Support/"
# Runtime files only. Never enumerate subscription directories or network ports.
CLIENTS = {
    "Clash Verge Rev": [SUPPORT + "io.github.clash-verge-rev.clash-verge-rev/" + f
                        for f in ("clash-verge.yaml", "config.yaml")],
    "Clash Verge": [SUPPORT + "io.github.zzzgydi.clash-verge/clash-verge.yaml"],
    "Clash Party": [SUPPORT + "mihomo-party/work/config.yaml", SUPPORT + "clash-party/work/config.yaml"],
    "ClashX Pro": [".config/clashxpro/config.yaml"],
    "ClashX.Meta": [".config/clash.meta/config.yaml"],
    "ClashX / Clash": [".config/clash/config.yaml", ".config/clash/config.yml"],
    "Mihomo": [".config/mihomo/config.yaml", ".config/mihomo/config.yml", ".config/mihomo/config.json"],
    "FlClash": [SUPPORT + "FlClash/config.yaml", SUPPORT + "FlClash/config.json"],
    "FlClash RS": [SUPPORT + "com.follow.clash.rs/config.yaml"],
    "Sparkle": [SUPPORT + "sparkle/work/config.yaml"],
    "MyClash": [SUPPORT + "MyClash/runtime/config.yaml"],
}
KEY = re.compile(r"""^['"]?(external-controller(?:-unix|-tls)?|secret)['"]?\s*:\s*(.*)$""")


def read_local(path, private=False):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
        st = os.fstat(stream.fileno())
        if (not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid()
                or st.st_mode & (0o077 if private else 0o022) or st.st_size > 8 * 1024 * 1024):
            raise ValueError("配置文件权限、大小或归属异常")
        return stream.read(8 * 1024 * 1024).decode("utf-8-sig")


def settings(path, include_secret=False):
    # Only simple top-level scalars. Never execute tags, anchors or includes.
    text = read_local(path)
    if text.lstrip().startswith("{"):
        data = json.loads(text)
        if not isinstance(data, dict):
            return {}
        return {k: v for k, v in data.items() if isinstance(v, str)
                and (k.startswith("external-controller") or (include_secret and k == "secret"))}
    values = {}
    for line in text.splitlines():
        m = KEY.fullmatch(line)
        if not m or (not include_secret and m[1] == "secret"):
            continue
        k, raw = m[1], m[2].strip()
        if k in values:
            raise ValueError("存在重复控制器字段")
        if raw.startswith('"'):
            value, end = json.JSONDecoder().raw_decode(raw)
            if raw[end:].strip() and not raw[end:].strip().startswith("#"):
                raise ValueError("配置字段格式异常")
        elif raw.startswith("'"):
            match = re.fullmatch(r"'((?:[^']|'')*)'\s*(?:#.*)?", raw)
            if not match:
                raise ValueError("配置字段格式异常")
            value = match[1].replace("''", "'")
        else:
            value = re.split(r"\s+#", raw, maxsplit=1)[0].strip()
            if value.startswith(("#", "!", "&", "*", "|", ">")):
                value = ""
        values[k] = value
    return values


def endpoint(data):
    for key, scheme in (("external-controller-tls", "https"), ("external-controller", "http")):
        value = data.get(key, "")
        match = re.fullmatch(r"(?:127\.0\.0\.1|localhost|0\.0\.0\.0|\[::\])?:(\d{1,5})", value)
        if match and 0 < int(match[1]) < 65536:
            return {"controller": f"{scheme}://127.0.0.1:{int(match[1])}"}
    path = data.get("external-controller-unix", "")
    if path.startswith("/") and path.isprintable():
        clash.validate_socket(path)
        return {"controller": "http://127.0.0.1", "socket": path}
    return {}


def discover():
    seen = set()
    for name, paths in CLIENTS.items():
        for path in paths:
            try:
                fields = endpoint(settings(HOME / path))
            except (OSError, ValueError, TypeError):
                continue
            if not fields:
                continue
            address = fields.get("socket") or fields["controller"]
            if address not in seen:
                yield {"name": name, "source": path, "address": address,
                       "ipc": bool(fields.get("socket"))}
                seen.add(address)
            break


def profiles():
    try:
        data = json.loads(read_local(FILE, private=True))
    except FileNotFoundError:
        return {}
    if not isinstance(data, dict) or not all(isinstance(e, dict) for e in data.values()):
        raise ValueError("控制器列表格式无效")
    return data


def load(key):
    if not isinstance(key, str) or not re.fullmatch("[0-9a-f]{32}", key):
        raise ValueError("无效的 Clash 配置标识")
    row = profiles().get(key)
    fields = clash.credentials() if row is None else dict(clash.credentials(row), profile=row.get("profile"))
    if fields["profile"] != key or not fields["proxy_port"] or not fields["group"]:
        raise ValueError("Clash 配置已变化，请重新确认")
    return fields


def identity(policy):
    return policy.get("profile") if policy.get("backend") == "clash" else policy.get("backend")


def listing(policy, saved, detect=True):
    items = []
    current = identity(policy)
    if nikki.FILE.is_file() or current == "nikki":
        items.append(dict(id="nikki", name="Nikki", address=f"{nikki.HOST}:{nikki.API_PORT}" if nikki.HOST else ""))
    if guard.CLEARPATH_SOCKET.is_socket() or current == "clearpath":
        items.append(dict(id="clearpath", name="澄径 ClearPath", address="本机 · 自动获取"))
    if guard.lumaroute_config().is_file() or current == "lumaroute":
        items.append(dict(id="lumaroute", name="LumaRoute", address="本机 · 仅 Claude 原生"))
    for key, item in saved.items():
        items.append(dict(id=key, name=item["name"], address=item.get("socket") or item["controller"],
                          removable=True, group=item.get("group", ""), port=item.get("proxy_port","")))
    if clash.FILE.is_file():
        try:
            old = clash.credentials()
            if old["profile"] not in saved:
                items.append(dict(id=old["profile"], name="Clash API",
                                  address=old.get("socket") or old["controller"]))
        except (ValueError, OSError):
            pass
    return dict(current=current, items=items, detected=list(discover()) if detect else [])


def prepare(payload):
    name = payload.get("name", "").strip()
    if not name or len(name) > 40 or not name.isprintable():
        raise ValueError("请填写 1 至 40 个字符的名称")
    fields = {k: payload.get(k, "") for k in ("secret","username","password","group","proxy_port")}
    source = payload.get("source")
    if source:
        if not any(source in paths for paths in CLIENTS.values()):
            raise ValueError("未知的本机配置来源")
        data = settings(HOME / source, include_secret=not fields["secret"])
        found = endpoint(data)
        if not found or (found.get("socket") or found["controller"]) != payload.get("controller"):
            raise ValueError("本机控制地址已变化，请重新检测")
        fields.update(found)
        if not found.get("socket") and not fields["secret"]:
            fields["secret"] = data.get("secret","")
    else:
        fields["controller"] = payload.get("controller", "")
    return dict(clash.credentials(fields), name=name)


def handle(payload, policy, activate):
    if not isinstance(payload, dict):
        raise ValueError("控制器请求格式无效")
    action = payload.get("action")
    key = payload.get("id")
    saved = profiles()
    if action == "list":
        return listing(policy, saved)
    if action == "remove":
        if key == identity(policy) or key not in saved:
            raise ValueError("请先切换出口，当前配置不能删除")
        del saved[key]
        route.write_json(FILE, saved)
        return listing(policy, saved)
    if action not in ("save", "probe", "activate"):
        raise ValueError("不支持的控制器操作")
    expected = payload.get("chain") if action == "activate" else []
    if action == "activate" and (not isinstance(expected, list) or len(expected) < 2):
        raise ValueError("请先验证并确认策略链")
    if action == "save":
        fields = prepare(payload)
        if any(row["name"].casefold() == fields["name"].casefold()
               for row in listing(policy, saved, detect=False)["items"]):
            raise ValueError("名称已使用，请换一个名称")
        key = uuid.uuid4().hex
    elif key in ("nikki", "clearpath", "lumaroute"):
        fields = None
    else:
        fields = load(key)

    backend = "clash" if fields else key
    if fields:
        state = clash.snapshot(expected, fields, probe=True)
    elif key == "nikki":
        state = nikki.snapshot(expected, probe=True)
    else:
        state = guard.snapshot(expected, backend=key)
    if state.get("error") or not state.get("chain"):
        raise ValueError(state.get("error") or "未找到可信策略链")
    chain = state["chain"]
    if expected and chain != expected:
        raise ValueError("策略链已变化，请重新确认")
    port = state.get("proxy_port")
    if fields:
        fields.update(profile=key, proxy_port=str(port), group=chain[0])
    if action == "save":
        saved[key] = fields
        route.write_json(FILE, saved)
    elif action == "activate":
        if fields:
            if payload.get("port") != port:
                raise ValueError("代理端口已变化，请重新确认")
            activate(chain, backend, profile=key)
        else:
            activate(chain, backend)
    return dict(id=key, backend=backend, chain=chain, port=port)
