"""Per-session HTTPS CONNECT and HTTP MCP gate for Clearpath and Nikki. No TLS interception or public fallback."""
from contextlib import contextmanager
import http.client
import ipaddress
import re
import os
import secrets
import session_tools
import storage
import select
import socket
import socketserver
import subprocess
import threading
from urllib.parse import urlsplit

import mihomo_guard

LOOPBACK = "127.0.0.1"
SANDBOX = "/usr/bin/sandbox-exec"
LOCAL_NAMES = session_tools.LOCAL_NAMES
# Reserve common proxy ports even if the proxy was down when the CLI started.
PROXY_PORTS = frozenset({1080, 6152, 6153, 7890, 7891, 7892, 7893, 9090,
                         10808, 10809, 17890, 17891, 17897})


def listening_ports():
    """Return local TCP listeners, including wildcard and IPv6 sockets."""
    output = subprocess.check_output(
        ["/usr/sbin/netstat", "-anv", "-p", "tcp"], timeout=2, stderr=subprocess.DEVNULL)
    owners = {}
    for row in output.splitlines():
        fields = row.split()
        if not fields or not fields[0].startswith(b"tcp") or b"LISTEN" not in fields:
            continue
        if len(fields) < 6 or fields[5] != b"LISTEN":
            raise ValueError("无法识别本机 TCP 监听端口")
        port = int(fields[3].rsplit(b".", 1)[-1])
        if not 0 < port <= 65535:
            raise ValueError("本机 TCP 端口无效")
        pid = int(fields[10]) if len(fields) > 10 and fields[10].isdigit() else 0
        owners.setdefault(port, set()).add(pid)
    return set(owners) - session_tools.database_ports(owners)


def sandbox_profile(port, dev):
    base = '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))'
    strict = base + f'(allow network-outbound (remote tcp "localhost:{port}"))'
    if not dev:
        return strict
    try:
        busy = listening_ports()
    except (OSError, ValueError, subprocess.SubprocessError):
        return strict
    # Our own gate is already listening. If it is missing, the snapshot
    # cannot be trusted. Never open loopback on an empty or partial result.
    if port not in busy or len(busy) > 512:
        return strict
    blocked = (busy | PROXY_PORTS | {mihomo_guard.CLEARPATH_PORT}) - {port}
    rules = ''.join(f'(deny network-outbound (remote tcp "localhost:{n}"))'
                    for n in sorted(blocked))
    return base + '(allow network-outbound (remote tcp "localhost:*"))' + rules


def restricted(command, env, port):
    # Applied to this CLI and its descendants only. A client ignoring its
    # proxy environment must still be unable to open an Internet socket.
    if type(port) is not int or not 0 < port < 65536:
        raise ValueError("本地转发端口无效")
    dev = env.get("AI_ROUTE_LOOPBACK", "1") == "1"
    profile = sandbox_profile(port, dev)
    env = session_tools.environment(env, port)
    return [SANDBOX, "-p", profile, *command], env


def tail_interface(ip):
    output = subprocess.check_output(["/sbin/route", "-n", "get", ip],
                                     stderr=subprocess.DEVNULL, timeout=1)
    iface = re.search(rb"(?m)^\s*interface:\s*(utun[0-9]+)\s*$", output)
    if not iface:
        raise ValueError("未找到 Tailscale 子网路由")
    return iface[1].decode()


def direct_endpoints(urls):
    """Only an explicitly selected HTTPS endpoint may use the system route."""
    result = set()
    for url in ((urls,) if isinstance(urls, str) else urls or ()):
        target = urlsplit(url)
        host = (target.hostname or "").rstrip(".")
        if (target.scheme != "https" or not host or target.username is not None
                or target.password is not None or target.port == 0 or local_target(host)):
            raise ValueError("直连供应商必须使用有效的 HTTPS 地址")
        if host in mihomo_guard.AI_TARGETS:
            raise ValueError("受保护的 AI 服务不能绕过代理")
        result.add((host, target.port or 443))
    return result


def connect_provider(host, port):
    # Resolve at connection time. Public and private routes are both valid.
    for family, kind, proto, _, address in socket.getaddrinfo(host, port, type=socket.SOCK_STREAM):
        ip = ipaddress.ip_address(address[0])
        ip = getattr(ip, "ipv4_mapped", None) or ip
        if ip.is_loopback or ip.is_unspecified or ip.is_link_local or ip.is_multicast:
            continue
        upstream = socket.socket(family, kind, proto)
        try:
            upstream.settimeout(10)
            upstream.connect(address)
            return upstream
        except OSError:
            upstream.close()
    raise OSError("No reachable provider address")


def tail_index(addr):
    iface = tail_interface(addr)
    if iface != tail_interface("100.100.100.100"):
        raise ValueError("供应商未走 Tailscale，已阻止")
    ips = subprocess.check_output(["/sbin/ifconfig", iface], timeout=1, stderr=subprocess.DEVNULL)
    if not any(ipaddress.IPv4Address(ip.decode()) in ipaddress.ip_network("100.64.0.0/10")
               for ip in re.findall(rb"\binet ([0-9.]+)", ips)):
        raise ValueError("无法确认 Tailscale 网卡")
    return socket.if_nametoindex(iface)


def relay(client, upstream):
    while True:
        readable, _, _ = select.select([client, upstream], [], [], 600)
        if not readable:
            return
        for src in readable:
            buf = src.recv(65536)
            if not buf:
                return
            (upstream if src is client else client).sendall(buf)


def mcp_endpoint():
    """An unconfigured machine has no private MCP exception."""
    try:
        url = storage.local_endpoints()["mcp_url"]
        parsed = urlsplit(url)
        ip = ipaddress.IPv4Address(parsed.hostname)
        if (parsed.port and url == f"http://{ip}:{parsed.port}/mcp"
                and any(ip in ipaddress.ip_network(net) for net in
                        ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))):
            return parsed
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        pass
    return None


def open_tunnel(host, port, router):
    if isinstance(router, dict):
        import clash
        return clash.tunnel(host, port, router)
    if router is True:
        import nikki
        return nikki.tunnel(host, port)
    proxy = http.client.HTTPConnection(LOOPBACK, mihomo_guard.CLEARPATH_PORT, timeout=10)
    try:
        proxy.set_tunnel(host, port)
        proxy.connect()
        return proxy
    except BaseException:
        proxy.close()
        raise


def forward_mcp(client, endpoint, method, lines, pending, verify, router):
    # One bounded request per connection. Do not turn an HTTP keep-alive
    # socket into an unchecked relay for a second request.
    headers = {}
    for line in lines:
        name, sep, value = line.partition(b":")
        name = name.lower()
        if (not sep or not re.fullmatch(rb"[a-z0-9_-]+", name) or name in headers
                or any(c in value for c in (b"\r", b"\n", b"\x00"))):
            return
        headers[name] = value.strip()
    if headers.get(b"host") != endpoint.netloc.encode() or b"transfer-encoding" in headers:
        return
    length = headers.get(b"content-length", b"0")
    if not re.fullmatch(rb"[0-9]{1,10}", length) or len(pending) > int(length):
        return
    expect = headers.pop(b"expect", b"").lower()
    if expect not in (b"", b"100-continue"):
        return
    for name in (b"connection", b"proxy-connection", b"proxy-authorization",
                 b"keep-alive", b"upgrade", b"te", b"trailer"):
        headers.pop(name, None)
    verify()
    proxy = open_tunnel(endpoint.hostname, endpoint.port, router)
    try:
        if expect:
            client.sendall(b"HTTP/1.1 100 Continue\r\n\r\n")
        request = method + b" /mcp HTTP/1.1\r\n"
        request += b"".join(k + b": " + v + b"\r\n" for k, v in headers.items())
        proxy.send(request + b"Connection: close\r\n\r\n" + pending)
        remaining = int(length) - len(pending)
        while remaining:
            chunk = client.recv(min(65536, remaining))
            if not chunk:
                return
            proxy.send(chunk)
            remaining -= len(chunk)
        proxy.sock.settimeout(600)
        while chunk := proxy.sock.recv(65536):
            client.sendall(chunk)
    finally:
        proxy.close()


def local_target(host):
    # A loopback request must go through the child's sandbox, never back
    # through a proxy (where localhost would refer to the proxy machine).
    host = host.rstrip(".").lower()
    if host == "localhost" or host.endswith(".localhost"):
        return True
    try:
        address = ipaddress.IPv4Address(socket.inet_aton(host))
    except OSError:
        return False
    return address.is_loopback or address.is_unspecified


class SessionServer(socketserver.ThreadingTCPServer):
    daemon_threads = True

    def __init__(self, verify, router, bypass_url):
        self.session_key = secrets.token_bytes(32)
        self.verify = verify
        self.router = router
        self.mcp = mcp_endpoint()
        self.lock = threading.Lock()
        self.clients = set()
        self.providers = direct_endpoints(bypass_url)
        super().__init__((LOOPBACK, 0), Tunnel)

    def disconnect(self):
        with self.lock:
            clients = list(self.clients)
        for conn in clients:
            try:
                conn.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


class Tunnel(socketserver.BaseRequestHandler):
    def handle(self):
        with self.server.lock:
            self.server.clients.add(self.request)
        try:
            self.forward()
        finally:
            with self.server.lock:
                self.server.clients.discard(self.request)

    def forward(self):
        client = self.request
        client.settimeout(10)
        try:
            data = b""
            while b"\r\n\r\n" not in data:
                block = client.recv(4096)
                if not block or len(data) + len(block) > 16384:
                    return
                data += block
            head, pending = data.split(b"\r\n\r\n", 1)
            lines = head.split(b"\r\n")
            if lines[0].startswith(b"AI-ROUTE "):
                session_tools.confirm(self.server, client, lines[0])
                return
            match = re.fullmatch(rb"CONNECT ([a-zA-Z0-9._-]+):([0-9]{1,5}) HTTP/1\.[01]",
                                 lines[0])
            if not match:
                endpoint = self.server.mcp
                plain = re.fullmatch(rb"(POST|GET) (\S+) HTTP/1\.[01]", lines[0])
                if plain and endpoint and plain[2] == endpoint.geturl().encode():
                    forward_mcp(client, endpoint, plain[1], lines[1:], pending, self.server.verify, self.server.router)
                    return
                client.sendall(b"HTTP/1.1 405 CONNECT Required\r\n\r\n")
                return
            host, port = match[1].decode().lower(), int(match[2])
            if not 0 < port < 65536 or local_target(host):
                return
            self.server.verify()
            host = host.rstrip(".")
            with self.server.lock:
                target = (host, port) in self.server.providers
                if not target and any(k[0] == host for k in self.server.providers):
                    return
            # macOS nc -X connect requires a 1.0 status for its 1.0 CONNECT.
            version = lines[0].rsplit(b" ",1)[-1]
            success = version + b" 200 Connection Established\r\n\r\n"
            if target:
                with connect_provider(host, port) as upstream:
                    self.bridge(upstream, success, pending)
            else:
                proxy = open_tunnel(host, port, self.server.router)
                try:
                    self.bridge(proxy.sock, success, pending)
                finally:
                    proxy.close()
        except (ValueError, OSError, subprocess.SubprocessError, http.client.HTTPException):
            # Closing the socket is sufficient, including after a partial tunnel.
            return


    def bridge(self, upstream, success, pending):
        self.request.sendall(success)
        if pending:
            upstream.sendall(pending)
        self.request.settimeout(None)
        upstream.settimeout(None)
        relay(self.request, upstream)


@contextmanager
def session(command, env, verify, bypass_url=None, *, router=False, on_ready=None):
    with SessionServer(verify, router, bypass_url) as server:
        thread = threading.Thread(target=server.serve_forever, args=(0.1,), daemon=True)
        thread.start()
        try:
            port = server.server_address[1]
            args, settings = restricted(command, env, port)
            settings[session_tools.PARENT] = f"{os.getpid()}:{port}:{server.session_key.hex()}"
            if on_ready:
                on_ready(server.disconnect)
            yield args, settings
        finally:
            server.shutdown()
            server.disconnect()
            thread.join()
