"""Clash-compatible controller and HTTP CONNECT on the same private host."""
import base64
from contextlib import closing
import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import time
from urllib.parse import urlsplit

import mihomo_guard as guard
import storage

FILE = storage.config(storage.HOME) / "clash.json"
NETWORKS = tuple(map(ipaddress.ip_network, (
    "127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"
)))


def credentials(fields=None):
    stored = fields is None
    if stored:
        try:
            info = FILE.lstat()
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise ValueError("Clash 凭据文件权限异常")
            fields = json.loads(FILE.read_text())
        except (OSError, json.JSONDecodeError):
            raise ValueError("请先配置 Clash API") from None
    if not isinstance(fields, dict):
        raise ValueError("Clash 配置格式无效")
    values = {k: fields.get(k, "") for k in ("controller", "secret", "username", "password", "group", "proxy_port")}
    if not all(isinstance(x, str) and len(x) <= 1024 and (not x or x.isprintable()) for x in values.values()):
        raise ValueError("Clash 字段格式无效")
    ipc = fields.get("socket")
    try:
        raw = values["controller"].strip()
        url = urlsplit(raw if "://" in raw else "http://" + raw)
        host = ipaddress.IPv4Address("127.0.0.1" if url.hostname == "localhost" else url.hostname)
        if (url.scheme not in ("http", "https") or (not url.port and not ipc) or url.username is not None
                or url.path not in ("", "/") or url.query or url.fragment or not any(host in n for n in NETWORKS)):
            raise ValueError()
    except (TypeError, ValueError):
        raise ValueError("控制器请填本机或私网 IPv4:端口，可带 http:// 或 https://") from None
    values["controller"] = f"{url.scheme}://{host}" + (f":{url.port}" if url.port else "")
    if ipc:
        if (not isinstance(ipc, str) or not ipc.startswith("/") or not ipc.isprintable()
                or values["controller"] != "http://127.0.0.1" or values["secret"]):
            raise ValueError("本机控制套接字无效")
        validate_socket(ipc)
        values["socket"] = ipc
    elif not re.fullmatch(r"[!-~]+", values["secret"]):
        raise ValueError("请填写 Clash 控制器密钥")
    if bool(values["username"]) != bool(values["password"]) or ":" in values["username"]:
        raise ValueError("代理用户名与密码需同时填写或同时留空")
    port = values["proxy_port"]
    if port and (not re.fullmatch(r"[0-9]{1,5}", port) or not 1 <= int(port) <= 65535):
        raise ValueError("代理端口无效")
    if stored:
        values["profile"] = fields.get("profile")
        if not port or not values["group"] or not re.fullmatch("[a-f0-9]{32}", values["profile"] or ""):
            raise ValueError("Clash 配置不完整，请重新确认")
    return values


def validate_socket(path):
    info = os.lstat(path)
    parent = Path(path).parent.stat()
    if (not stat.S_ISSOCK(info.st_mode) or info.st_uid != os.getuid()
            or parent.st_uid not in (0, os.getuid())
            or (parent.st_mode & 0o022 and not parent.st_mode & stat.S_ISVTX)):
        raise ValueError("本机套接字归属或目录权限不可信")


class LocalSocket(http.client.HTTPConnection):
    def __init__(self, path):
        super().__init__("127.0.0.1", timeout=2)
        self.path = path

    def connect(self):
        validate_socket(self.path)
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)
        if hasattr(self.sock, "getpeereid") and self.sock.getpeereid()[0] != os.getuid():
            self.close()
            raise ValueError("控制套接字进程归属不匹配")


def connection(host, port, timeout, secure=False):
    import nikki
    if host == nikki.HOST:
        cls = nikki.HomeHTTPSConnection if secure else nikki.HomeConnection
    else:
        cls = http.client.HTTPSConnection if secure else http.client.HTTPConnection
    return cls(host, port, timeout=timeout)


class Controller:
    def __init__(self, fields):
        self.fields = fields
        u = urlsplit(fields["controller"])
        self.conn = (LocalSocket(fields["socket"]) if fields.get("socket")
                     else connection(u.hostname, u.port, 2, u.scheme == "https"))
        self.source = None
        self.port = None

    def close(self):
        self.conn.close()

    def read(self, endpoint):
        headers = {} if self.fields.get("socket") else {"Authorization": "Bearer " + self.fields["secret"]}
        self.conn.request("GET", "/" + endpoint, headers=headers)
        if not self.fields.get("socket"):
            self.source = self.conn.sock.getsockname()[0]
        response = self.conn.getresponse()
        if response.status in (401, 403):
            raise ValueError("Clash 控制器密钥无效")
        if response.status != 200:
            raise ValueError(f"Clash 不支持 /{endpoint} 或接口不可用")
        body = response.read(4 * 1024 * 1024 + 1)
        if len(body) > 4 * 1024 * 1024:
            raise ValueError("Clash 响应过大")
        data = json.loads(body)
        if not isinstance(data, dict):
            raise ValueError("Clash 响应格式异常")
        if endpoint == "configs":
            ports = [data.get(k) for k in ("mixed-port","port")]
            ports = [p for p in ports if type(p) is int and 0 < p <= 65535]
            if not ipaddress.ip_address(self.conn.host).is_loopback and data.get("allow-lan") is not True:
                raise ValueError("控制器未开放局域网代理")
            selected = self.fields["proxy_port"]
            if not ports or selected and int(selected) not in ports:
                raise ValueError("HTTP 或混合端口未开放或已变化，请重新确认")
            self.port = int(selected) if selected else ports[0]
            if not self.fields.get("socket") and self.port == self.conn.port:
                raise ValueError("代理端口不能与控制器相同")
        if endpoint == "connections" and isinstance(data.get("connections"), list):
            if not ipaddress.ip_address(self.conn.host).is_loopback:
                data["connections"] = [c for c in data["connections"] if c["metadata"]["sourceIP"] == self.source]
        return data


def tunnel(host, port, fields):
    proxy = connection(urlsplit(fields["controller"]).hostname, int(fields["proxy_port"]), 6)
    headers = {}
    if fields["username"]:
        pair = (fields["username"] + ":" + fields["password"]).encode()
        headers["Proxy-Authorization"] = "Basic " + base64.b64encode(pair).decode("ascii")
    try:
        proxy.set_tunnel(host, port, headers)
        proxy.connect()
        return proxy
    except (OSError, http.client.HTTPException, subprocess.SubprocessError) as exc:
        proxy.close()
        if "407" in str(exc):
            raise ValueError("代理要求认证，请检查代理用户名与密码。控制器密钥不用于代理认证。") from None
        raise ValueError("Clash 代理未能建立 CONNECT 隧道") from None


def snapshot(expected=(), fields=None, probe=False):
    state = dict(at=time.time(), running=False, mode="", chain=[], active=0)
    try:
        auth = credentials(fields)
        with closing(Controller(auth)) as controller:
            guard.inspect(controller.read, state, expected, "clash", group=auth["group"] or None)
            state["proxy_port"] = controller.port
            if probe:
                with closing(tunnel(guard.TARGET, 443, dict(auth, proxy_port=str(controller.port)))):
                    pass
    except (KeyError, TypeError, AttributeError, RecursionError, UnicodeError, json.JSONDecodeError):
        state["error"] = "Clash 返回的数据格式异常"
    except (OSError, http.client.HTTPException, subprocess.SubprocessError):
        state["error"] = "Clash 控制器不可用，请检查地址及网络"
    except ValueError as exc:
        state["error"] = str(exc)
    return state
