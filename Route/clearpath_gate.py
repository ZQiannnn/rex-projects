"""Per-session CONNECT and HTTP proxy for Clearpath, Nikki and Clash. No TLS interception or public fallback."""
from contextlib import contextmanager
import http.client
import ipaddress
import re
import os
import secrets
import session_tools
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


def sandbox_profile(port, dev, reserved=()):
    base = '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))'
    if not dev:
        return base + f'(allow network-outbound (remote tcp "localhost:{port}"))'
    # Existing dev servers and new ones get the same policy. Only the gate
    # may use the known local proxy/controller ports.
    blocked = (PROXY_PORTS | {mihomo_guard.CLEARPATH_PORT} | set(reserved)) - {port}
    if any(type(n) is not int or not 0 < n <= 65535 for n in blocked):
        raise ValueError("本地转发端口无效")
    rules = ''.join(f'(deny network-outbound (remote tcp "localhost:{n}"))'
                    for n in sorted(blocked))
    return base + '(allow network-outbound (remote tcp "localhost:*"))' + rules


def restricted(command, env, port, reserved=()):
    # Applied to this CLI and its descendants only. A client ignoring its
    # proxy environment must still be unable to open an Internet socket.
    if type(port) is not int or not 0 < port < 65536:
        raise ValueError("本地转发端口无效")
    dev = env.get("AI_ROUTE_LOOPBACK", "1") == "1"
    profile = sandbox_profile(port, dev, reserved)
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


def forward_http(client, server, lines, pending):
    # Accept absolute-form HTTP requests only. The upstream CONNECT proxy
    # resolves the destination and applies its normal routing rules.
    match = re.fullmatch(rb"(GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS) (http://[!-~]+) HTTP/1\.[01]", lines[0])
    if not match:
        client.sendall(b"HTTP/1.1 405 Method Not Allowed\r\nConnection: close\r\n\r\n")
        return
    method, url = match.groups()
    if b"#" in url or b"\\" in url:
        return
    endpoint = urlsplit(url.decode("ascii"))
    if not re.fullmatch(r"[a-zA-Z0-9._-]+(?::[0-9]{1,5})?", endpoint.netloc):
        return
    host = endpoint.hostname.rstrip(".")
    port = 80 if endpoint.port is None else endpoint.port
    if not server.allows_destination(host, port) or host in mihomo_guard.AI_TARGETS:
        client.sendall(b"HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n")
        return
    path = (endpoint.path or "/") + ("?" + endpoint.query if b"?" in url else "")
    # One bounded request per connection. Do not turn an HTTP keep-alive
    # socket into an unchecked relay for a second request.
    headers = {}
    for line in lines[1:]:
        name, sep, value = line.partition(b":")
        name = name.lower()
        if (not sep or not re.fullmatch(rb"[a-z0-9_-]+", name) or name in headers
                or any(c in value for c in (b"\r", b"\n", b"\x00"))):
            return
        headers[name] = value.strip()
    if headers.get(b"host", b"").lower() != endpoint.netloc.lower().encode():
        return
    if b"transfer-encoding" in headers or b"upgrade" in headers:
        client.sendall(b"HTTP/1.1 501 Not Implemented\r\nConnection: close\r\n\r\n")
        return
    length = headers.get(b"content-length", b"0")
    if not re.fullmatch(rb"[0-9]{1,10}", length) or len(pending) > int(length):
        return
    expect = headers.pop(b"expect", b"").lower()
    if expect not in (b"", b"100-continue"):
        return
    for token in headers.get(b"connection", b"").lower().split(b","):
        name = token.strip()
        if name in (b"host", b"content-length"):
            return
        headers.pop(name, None)
    for name in (b"connection", b"proxy-connection", b"proxy-authorization",
                 b"keep-alive", b"te", b"trailer"):
        headers.pop(name, None)
    server.verify()
    proxy = open_tunnel(host, port, server.router)
    try:
        if expect:
            client.sendall(b"HTTP/1.1 100 Continue\r\n\r\n")
        request = method + b" " + path.encode("ascii") + b" HTTP/1.1\r\n"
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


def ipv4_literal(host):
    try:
        return ipaddress.IPv4Address(socket.inet_aton(host))
    except OSError:
        return None


def local_target(host):
    # A loopback request must go through the child's sandbox, never back
    # through a proxy (where localhost would refer to the proxy machine).
    host = host.rstrip(".").lower()
    address = ipv4_literal(host)
    if address is not None:
        return address.is_loopback or address.is_unspecified
    return host == "localhost" or host.endswith(".localhost")


class SessionServer(socketserver.ThreadingTCPServer):
    daemon_threads = True

    def __init__(self, verify, router, bypass_url, proxy_ports):
        self.session_key = secrets.token_bytes(32)
        self.verify = verify
        self.router = router
        self.proxy_host = LOOPBACK
        self.proxy_ports = set(proxy_ports)
        if isinstance(router, dict):
            controller = urlsplit(router["controller"])
            self.proxy_host = controller.hostname
            self.proxy_ports.add(int(router["proxy_port"]))
            if controller.port:
                self.proxy_ports.add(controller.port)
        elif router is True:
            import nikki
            self.proxy_host = nikki.HOST
            self.proxy_ports.update((nikki.API_PORT, nikki.MIXED_PORT))
        self.lock = threading.Lock()
        self.clients = set()
        self.providers = direct_endpoints(bypass_url)
        super().__init__((LOOPBACK, 0), Tunnel)

    def allows_destination(self, host, port):
        if not host or not 0 < port <= 65535 or local_target(host):
            return False
        # Also protect a LAN router's control and proxy listeners without
        # reserving the same custom ports on the developer's own Mac.
        return port not in self.proxy_ports or str(ipv4_literal(host)) != self.proxy_host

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
                forward_http(client, self.server, lines, pending)
                return
            host, port = match[1].decode().lower().rstrip("."), int(match[2])
            if not self.server.allows_destination(host, port):
                return
            self.server.verify()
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
def session(command, env, verify, bypass_url=None, *, router=False, proxy_ports=(), on_ready=None):
    with SessionServer(verify, router, bypass_url, proxy_ports) as server:
        thread = threading.Thread(target=server.serve_forever, args=(0.1,), daemon=True)
        thread.start()
        try:
            port = server.server_address[1]
            reserved = server.proxy_ports if server.proxy_host == LOOPBACK else ()
            args, settings = restricted(command, env, port, reserved)
            settings[session_tools.PARENT] = f"{os.getpid()}:{port}:{server.session_key.hex()}"
            if on_ready:
                on_ready(server.disconnect)
            yield args, settings
        finally:
            server.shutdown()
            server.disconnect()
            thread.join()
