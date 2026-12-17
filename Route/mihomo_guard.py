"""Observe the local AI policy through an authenticated Mihomo controller."""
import http.client
import json
import os
from pathlib import Path
import re
import socket
import stat
import sqlite3
import subprocess
from contextlib import closing
import time

TARGET = "api.anthropic.com"
CLEARPATH_SOCKET = Path("/var/run/clearpath/helper.sock")
CLEARPATH_PORT = 7890
ROOT_UID = 0
CLIENTS = ("lumaroute", "clearpath", "nikki", "clash")
AI_TARGETS = (TARGET, "api.openai.com", "chatgpt.com")

GROUP = "💬 AI 服务"
RULE_SET = "category-ai-!cn"


def lumaroute_config():
    return Path.home() / "Library/Application Support/LumaRoute/lumaroute.sqlite"


def online():
    result = subprocess.run(["/usr/sbin/scutil", "--nwi"], capture_output=True, timeout=0.4)
    return result.returncode == 0 and any(b"REACH :" in line and b"(Reachable)" in line
                                         for line in result.stdout.splitlines())


def controller(path):
    # Privileged TUN runs in a separate runtime directory. Use the same
    # port and credential source as the GUI, never a stale preview YAML.
    if path.is_symlink() or path.stat().st_uid != os.getuid():
        raise ValueError("LumaRoute 配置归属异常")
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=0.2)) as db:
        db.execute("BEGIN")
        row = db.execute("SELECT payload FROM app_state WHERE id=1").fetchone()
        token = db.execute("SELECT value FROM secrets WHERE name='controller-secret'").fetchone()
        if not row or not token:
            raise ValueError("LumaRoute 控制接口未初始化")
        port = json.loads(row[0])["settings"]["controllerPort"]
        secret = token[0]
    if type(port) is not int or not 0 < port <= 65535:
        raise ValueError("本机控制接口端口无效")
    if not re.fullmatch(r"[!-~]{1,512}", secret):
        raise ValueError("本机控制接口未启用有效鉴权")
    return port, secret


def _frame_bytes(sock, count):
    data = bytearray()
    while len(data) < count:
        chunk = sock.recv(count - len(data))
        if not chunk:
            raise ValueError("澄径服务响应不完整")
        data.extend(chunk)
    return bytes(data)


def clearpath_controller():
    # Clearpath v7.2.2 helper/src/protocol.rs. Only request status. Never
    # discover arbitrary local ports or persist/log the controller token.
    path = CLEARPATH_SOCKET
    parent = path.parent.lstat()
    info = path.lstat()
    if (not stat.S_ISDIR(parent.st_mode) or parent.st_uid != ROOT_UID or parent.st_mode & 0o022
            or not stat.S_ISSOCK(info.st_mode) or info.st_uid != os.getuid()
            or info.st_mode & 0o077):
        raise ValueError("澄径服务权限异常")
    request = b'{"v":1,"command":{"cmd":"status"}}'
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(0.5)
        sock.connect(str(path))
        sock.sendall(len(request).to_bytes(4, "big") + request)
        length = int.from_bytes(_frame_bytes(sock, 4), "big")
        if not 0 < length <= 65536:
            raise ValueError("澄径服务响应长度异常")
        answer = json.loads(_frame_bytes(sock, length))
    if answer.get("protocol") != 1 or answer.get("ok") is not True:
        raise ValueError("澄径服务版本或状态异常")
    core = answer.get("status") or {}
    if core.get("phase") != "running" or core.get("tun") is not True:
        raise ValueError("澄径未就绪，请检查内核和 TUN")
    address = re.fullmatch(r"127[.]0[.]0[.]1:([1-9][0-9]{0,4})", core["controller"])
    if not address or int(address[1]) > 65535 or not re.fullmatch(r"[a-fA-F0-9]{48}", core["secret"]):
        raise ValueError("澄径控制接口地址或鉴权异常")
    return int(address[1]), core["secret"]


class Controller(http.client.HTTPConnection):
    def __init__(self, path, backend="lumaroute"):
        if backend == "clearpath":
            port, self._token = clearpath_controller()
        elif backend == "lumaroute":
            port, self._token = controller(path)
        else:
            raise ValueError("未知联动客户端")
        super().__init__("127.0.0.1", port, timeout=0.35)

    def read_state(self, endpoint):
        self.request("GET", "/" + endpoint, headers={"Authorization": "Bearer " + self._token})
        response = self.getresponse()
        if response.status != 200:
            raise ValueError("控制接口返回异常，请检查客户端和鉴权")
        body = response.read(4 * 1024 * 1024 + 1)
        if len(body) > 4 * 1024 * 1024:
            raise ValueError("控制接口响应过大")
        return json.loads(body)


def resolve(proxies, group=GROUP):
    chain = []
    name = group
    while name and name not in chain and len(chain) < 16:
        item = proxies.get(name)
        if not isinstance(item, dict):
            break
        chain.append(name)
        kind = item.get("type", "").lower()
        if kind in ("selector", "urltest", "fallback"):
            name = item.get("now")
            if not isinstance(name, str) or name not in item.get("all", []):
                break
        elif (kind and kind not in ("direct", "reject", "rejectdrop", "pass", "compatible",
                                    "loadbalance", "relay", "global", "dns", "block")
              and not item.get("all") and len(chain) > 1):
            return chain
        else:
            break
    raise ValueError("AI 服务未选中可确认的代理节点")


def inspect(get, state, expected, backend="lumaroute", group=GROUP):
    cfg = get("configs")
    state.update(running=True, mode=cfg["mode"], tun=cfg.get("tun", {}).get("enable") is True)
    if state["mode"] != "rule":
        raise ValueError("客户端已离开规则模式")
    if backend not in ("nikki","clash") and not state["tun"]:
        raise ValueError("客户端 TUN 已关闭")
    if backend == "clearpath" and cfg.get("mixed-port") != CLEARPATH_PORT:
        raise ValueError("请将澄径混合端口设为 7890")
    if not online():
        raise ValueError("网络不可用")
    # Reuse the verified runtime config. Never export credentials or the full config.
    state["proxy_ports"] = sorted({p for key in ("mixed-port", "port", "socks-port", "redir-port", "tproxy-port")
                                   if type(p := cfg.get(key)) is int and 0 < p <= 65535})
    proxies = get("proxies")["proxies"]
    # Mihomo exposes selected groups and live flows, not Kite's route/match.
    # Check the rule before the first connection. Never call a remote probe.
    rules = get("rules")["rules"]
    if not isinstance(rules, list):
        raise ValueError("路由规则不可用")
    targets = AI_TARGETS if backend in ("clearpath", "nikki", "clash") else (TARGET,)
    provider_ok = None
    for target in targets:
        for rule in rules:
            if rule.get("extra", {}).get("disabled"):
                continue
            kind, value = rule["type"], rule["payload"].lower()
            explicit = (kind == "Domain" and value == target or
                        kind == "DomainSuffix" and (target == value or target.endswith("." + value)) or
                        kind == "DomainKeyword" and value in target)
            if explicit or kind == "Match" or (kind == "RuleSet" and value == RULE_SET):
                if not explicit and kind != "Match" and provider_ok is None:
                    provider_ok = get("providers/rules")["providers"][RULE_SET]["ruleCount"] > 0
                if group is None:
                    group = rule["proxy"]
                if rule["proxy"] != group or kind == "Match" or not (explicit or provider_ok):
                    raise ValueError(f"无法确认对应的 {target} 分流规则")
                break
        else:
            raise ValueError(f"未找到对应的 {target} 分流规则")
    chain = state["chain"] = resolve(proxies, group)
    if expected and chain != list(expected):
        raise ValueError("AI 策略链或节点已变化")
    flows = get("connections")["connections"]
    # Mihomo encodes an empty Go slice as JSON null. Missing field still fails.
    if flows is None:
        flows = []
    if not isinstance(flows, list):
        raise ValueError("连接状态不可用")
    for flow in flows:
        meta = flow["metadata"]
        if not any(str(meta.get(k, "")).lower().rstrip(".") in targets
                   for k in ("host", "sniffHost")):
            continue
        state["active"] += 1
        if flow.get("chains") != chain[::-1]:
            raise ValueError("AI 活跃连接与策略链不一致")


def snapshot(expected=(), *, path=None, backend="lumaroute"):
    state = dict(at=time.time(), running=False, tun=False, mode="", chain=[], active=0)
    try:
        conn = Controller(path or lumaroute_config(), backend)
        try:
            inspect(conn.read_state, state, expected, backend)
            if backend == "clearpath":
                state["proxy_ports"].append(conn.port)
        finally:
            conn.close()
    except FileNotFoundError:
        state["error"] = "未找到澄径后台服务" if backend == "clearpath" else "未找到客户端运行配置"
    except (json.JSONDecodeError, UnicodeError, TypeError, AttributeError, KeyError, RecursionError):
        state["error"] = "无法解析客户端状态"
    except ValueError as exc:
        state["error"] = str(exc)
    except (OSError, sqlite3.Error, subprocess.TimeoutExpired, http.client.HTTPException):
        state["error"] = "本机控制接口不可用"
    return state
