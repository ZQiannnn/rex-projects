"""Nikki on the home router. Keep controller and HTTP proxy credentials separate."""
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
import ssl
import subprocess
import time

import mihomo_guard as guard
import storage

def configured_host():
    value = storage.local_endpoints().get("nikki_host")
    try:
        address = ipaddress.IPv4Address(value)
    except (ValueError, TypeError):
        return None
    if any(address in ipaddress.ip_network(net) for net in ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16")):
        return str(address)
    return None


HOST = configured_host()
API_PORT = 9090
MIXED_PORT = 7893
FILE = storage.config(storage.HOME) / "nikki.json"


def credentials(fields=None):
    if fields is None:
        try:
            info = FILE.lstat()
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise ValueError("Nikki 凭据文件权限异常")
            fields = json.loads(FILE.read_text())
        except (OSError, json.JSONDecodeError):
            raise ValueError("请在联动菜单配置 Nikki") from None
    if not isinstance(fields, dict):
        raise ValueError("Nikki 配置格式无效")
    keys = ("secret", "username", "password")
    if not all(isinstance(fields.get(k), str) and 0 < len(fields[k]) <= 1024
               and fields[k].isprintable() for k in keys):
        raise ValueError("请填写 Nikki 控制器密钥、代理用户名和密码")
    if not re.fullmatch(r"[!-~]+", fields["secret"]) or ":" in fields["username"]:
        raise ValueError("Nikki 控制器密钥或代理用户名格式错误")
    return {k: fields[k] for k in keys}


def home_interface():
    """Only the home LAN or the verified Tailscale interface, never a web proxy."""
    if not HOST:
        raise ValueError("请在联动菜单配置 Nikki")
    output = subprocess.check_output(["/sbin/route", "-n", "get", HOST], timeout=1,
                                     stderr=subprocess.DEVNULL)
    match = re.search(rb"(?m)^\s*interface:\s*(\w+)\s*$", output)
    if not match:
        raise ValueError("Nikki 私网路由不可用")
    iface = match[1].decode()
    if iface.startswith("utun"):
        from clearpath_gate import tail_index
        return tail_index(HOST)
    info = subprocess.check_output(["/sbin/ifconfig", iface], timeout=1, stderr=subprocess.DEVNULL)
    if not any(ipaddress.IPv4Address(ip.decode()) in ipaddress.ip_network(f"{HOST}/24", strict=False)
               for ip in re.findall(rb"\binet ([0-9.]+)", info)):
        raise ValueError("未接入 Nikki 家庭局域网或 Tailscale")
    return socket.if_nametoindex(iface)


class HomeConnection(http.client.HTTPConnection):
    def connect(self):
        index = home_interface()
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.setsockopt(socket.IPPROTO_IP, getattr(socket, "IP_BOUND_IF", 25), index)
        self.sock.connect((HOST, self.port))
        self.source = self.sock.getsockname()[0]
        if self._tunnel_host:
            self._tunnel()


class HomeHTTPSConnection(HomeConnection):
    def connect(self):
        super().connect()
        self.sock = ssl.create_default_context().wrap_socket(self.sock, server_hostname=self.host)


def tunnel(host, port, fields=None):
    auth = credentials(fields)
    pair = (auth["username"] + ":" + auth["password"]).encode()
    basic = base64.b64encode(pair).decode("ascii")
    proxy = HomeConnection(HOST, MIXED_PORT, timeout=6)
    try:
        proxy.set_tunnel(host, port, {"Proxy-Authorization": "Basic " + basic})
        proxy.connect()
        return proxy
    except (OSError, http.client.HTTPException, subprocess.SubprocessError) as exc:
        proxy.close()
        if "407" in str(exc):
            raise ValueError("Nikki 代理认证失败，请检查代理用户名和密码") from None
        raise ValueError("Nikki 混合端口无法建立隧道") from None
    except BaseException:
        proxy.close()
        raise


class Controller(HomeConnection):
    def __init__(self, fields):
        super().__init__(HOST, API_PORT, timeout=1.8)
        self.auth = credentials(fields)

    def read_state(self, endpoint):
        self.request("GET", "/" + endpoint, headers={"Authorization": "Bearer " + self.auth["secret"]})
        response = self.getresponse()
        if response.status in (401, 403):
            raise ValueError("Nikki 控制器密钥无效")
        if response.status != 200:
            raise ValueError("Nikki 控制接口异常")
        body = response.read(4 * 1024 * 1024 + 1)
        if len(body) > 4 * 1024 * 1024:
            raise ValueError("Nikki 响应过大")
        result = json.loads(body)
        if endpoint == "configs":
            if result.get("mixed-port") != MIXED_PORT or result.get("allow-lan") is not True:
                raise ValueError("Nikki 未开放局域网混合端口 7893")
        if endpoint == "connections" and isinstance(result.get("connections"), list):
            # Other devices using the same router do not belong to this Mac.
            result["connections"] = [c for c in result["connections"]
                                     if c["metadata"].get("sourceIP") == self.source]
        return result


def snapshot(expected=(), fields=None, probe=False):
    state = dict(at=time.time(), running=False, mode="", chain=[], active=0)
    try:
        with closing(Controller(fields)) as controller:
            guard.inspect(controller.read_state, state, expected, "nikki")
            if probe:
                with closing(tunnel(guard.TARGET, 443, controller.auth)):
                    pass
    except (json.JSONDecodeError, KeyError, AttributeError, TypeError, RecursionError, UnicodeError):
        state["error"] = "Nikki 返回的数据格式异常"
    except ValueError as exc:
        state["error"] = str(exc)
    except (OSError, http.client.HTTPException, subprocess.SubprocessError):
        state["error"] = "Nikki 私网控制接口不可用"
    return state
