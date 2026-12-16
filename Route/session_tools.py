"""Per-session network settings for development tools and nested AI Route CLIs."""
import ctypes
import hashlib
import hmac
import os
from pathlib import Path
import re
import secrets
import socket
import subprocess
import sys

PARENT = 'AI_ROUTE_SESSION'
LOOPBACK = '127.0.0.1'
LOCAL_NAMES = 'localhost,127.0.0.1,::1,[::1]'


def environment(env, port):
    if type(port) is not int or not 0 < port < 65536:
        raise ValueError('本地转发端口无效')
    env = dict(env)
    proxy = f'http://{LOOPBACK}:{port}'
    for key in ('http_proxy','https_proxy','all_proxy'):
        env[key] = env[key.upper()] = proxy
    dev = env.get('AI_ROUTE_LOOPBACK', '1') == '1'
    env['NO_PROXY'] = env['no_proxy'] = LOCAL_NAMES if dev else ''
    if dev:
        # Keep SSH host verification and authentication in the original client.
        folder = str(Path(__file__).resolve().parent / 'dev-bin')
        init = str(Path(__file__).resolve().parent / 'dev-shell')
        env['AI_ROUTE_DEV_BIN'] = folder
        if env.get('ZDOTDIR') != init:
            env['AI_ROUTE_ORIGINAL_ZDOTDIR'] = env.get('ZDOTDIR','')
        env['ZDOTDIR'] = init
        env.setdefault('BASH_ENV', init + '/bash-env')
        search = env.get('PATH', os.defpath).split(os.pathsep)
        env['PATH'] = os.pathsep.join([folder] + [p for p in search if p != folder])
        if not env.get('GIT_SSH_COMMAND') and not env.get('GIT_SSH'):
            env['GIT_SSH_COMMAND'] = (f"/usr/bin/ssh -o 'ProxyCommand=/usr/bin/nc -X connect "
                                      f"-x {LOOPBACK}:{port} %h %p'")
        env['AI_ROUTE_SSH_PORT'] = str(port)
    return env


def in_sandbox():
    if sys.platform != 'darwin':
        return False
    try:
        return ctypes.CDLL(None).sandbox_check(os.getpid(), None, 0) == 1
    except (AttributeError, OSError):
        return False


def is_ancestor(pid, current):
    rows = subprocess.check_output(['/bin/ps','-axo','pid=,ppid='],timeout=2)
    parents = {int(p): int(parent) for p,parent in (row.split() for row in rows.splitlines())}
    for _ in range(128):
        if current <= 1:
            return False
        if current == pid:
            return True
        current = parents.get(current, 0)
    return False


def sign(key, data):
    return hmac.new(key, data, hashlib.sha256).hexdigest().encode()


def proof(agent, url):
    if agent not in ('claude','codex','pi'):
        raise ValueError('未知的 AI 客户端')
    if isinstance(url, tuple):
        url = "\n".join(url)
    return agent.encode() + b' ' + (hashlib.sha256(url.encode()).hexdigest().encode() if url else b'-')


def inherit(env, agent, bypass_url):
    """Reuse only a live verified parent, never apply sandbox-exec twice."""
    marker = os.environ.get(PARENT, '')
    match = re.fullmatch(r'([0-9]{1,9}):([0-9]{1,5}):([a-f0-9]{64})', marker)
    if not match or not in_sandbox():
        raise ValueError('无法确认父会话沙箱，请重新启动会话')
    port = int(match[2])
    result = environment(env, port)
    key = bytes.fromhex(match[3])
    data = (f"{match[1]} {os.getpid()} {secrets.token_hex(16)} ".encode()
            + proof(agent, bypass_url))
    request = b'AI-ROUTE ' + data + b' ' + sign(key, b'req '+data) + b'\r\n\r\n'
    with socket.create_connection((LOOPBACK,port),timeout=10) as sock:
        sock.sendall(request)
        with sock.makefile('rb') as reply:
            response = reply.readline(128).strip()
    if not hmac.compare_digest(response, sign(key, b'ok '+data)):
        raise ValueError('父会话已失效或策略校验失败')
    result[PARENT] = marker
    return result


def confirm(server, client, line):
    """Authenticate a health check only. No command or arbitrary URL is accepted."""
    match = re.fullmatch(rb'AI-ROUTE (([0-9]{1,9}) ([0-9]{1,9}) [a-f0-9]{32} (claude|codex|pi) (-|[a-f0-9]{64})) ([a-f0-9]{64})', line)
    if not match or not hmac.compare_digest(match[6], sign(server.session_key,b'req '+match[1])):
        return
    if int(match[2]) != os.getpid() or not is_ancestor(os.getpid(), int(match[3])):
        return
    server.verify()
    if match[5] != b'-':
        import route
        from clearpath_gate import direct_endpoints
        agent = match[4].decode()
        row = route.selected_provider(agent)
        urls = tuple(route.provider_urls(row, agent).values())
        if not row.get('bypass_proxy') or proof(agent, urls) != match[1].split(b' ',3)[3]:
            return
        endpoints = direct_endpoints(urls)
        with server.lock:
            server.providers.update(endpoints)
    client.sendall(sign(server.session_key,b'ok '+match[1]) + b'\n')


# Only recognize existing local services when the listener owner matches.
# In particular, a local proxy occupying a database port is not a database.
DATABASES = {
    'postgres': {5432}, 'postmaster': {5432}, 'mysqld': {3306},
    'mariadbd': {3306}, 'redis-server': {6379}, 'mongod': {27017},
    'com.docker.backend': {3306,5432,6379,27017,15432},
}


def database_ports(owners):
    candidates = {port:pids for port,pids in owners.items()
                  if port in (3306,5432,6379,27017,15432) and len(pids)==1 and 0 not in pids}
    if not candidates:
        return set()
    allowed = set()
    for port,pids in candidates.items():
        pid = next(iter(pids))
        try:
            name = subprocess.check_output(['/bin/ps','-p',str(pid),'-o','comm='],
                                           timeout=1,stderr=subprocess.DEVNULL).decode().strip()
            name = os.path.basename(name)
            if port in DATABASES.get(name, ()):
                allowed.add(port)
            elif name == 'socat' and port == 15432:
                args = subprocess.check_output(['/bin/ps','-ww','-p',str(pid),'-o','args='],
                                               timeout=1,stderr=subprocess.DEVNULL)
                if re.search(rb'(?i)\bTCP[46]?:[^\s,]+:5432(?:[\s,]|$)', args):
                    allowed.add(port)
        except (OSError, UnicodeError, subprocess.SubprocessError):
            continue
    return allowed
