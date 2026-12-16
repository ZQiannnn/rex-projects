import contextlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

import clearpath_gate as gate
import egress
import mihomo_guard as guard


@contextlib.contextmanager
def running(server):
    with server:
        th = threading.Thread(target=server.serve_forever, args=(.03,), daemon=True)
        th.start()
        try:
            yield server.server_address
        finally:
            server.shutdown()
            th.join()


class ControllerTests(unittest.TestCase):
    def test_authenticated_status_and_backend_isolation(self):
        chain = [guard.GROUP, "home", "test"]
        token = "ab" * 24
        cfg = {"mode":"rule", "tun":{"enable":True}, "mixed-port":7890}
        endpoints = {
            "/configs": cfg, "/connections": {"connections": []},
            "/proxies": {"proxies":{
                chain[0]: {"type":"Selector","now":"home","all":["home"]},
                "home":{"type":"Selector","now":"test","all":["test"]},
                "test":{"type":"AnyTLS"}}},
            "/rules":{"rules":[{"type":"RuleSet","payload":guard.RULE_SET,"proxy":guard.GROUP}]},
            "/providers/rules":{"providers":{guard.RULE_SET:{"ruleCount":3}}}}
        requests = []
        class API(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_GET(self):
                if self.headers.get('Authorization') != 'Bearer ' + token:
                    self.send_error(403)
                    return
                requests.append(self.path)
                self.send_response(200)
                self.end_headers()
                self.wfile.write(json.dumps(endpoints[self.path]).encode())

        class Helper(socketserver.BaseRequestHandler):
            def handle(self):
                n = int.from_bytes(guard._frame_bytes(self.request, 4), 'big')
                msg = json.loads(guard._frame_bytes(self.request, n))
                if msg != {"v":1, "command":{"cmd":"status"}}:
                    return
                reply = json.dumps({"protocol":1, "ok":True, "status":core}).encode()
                self.request.sendall(len(reply).to_bytes(4, 'big') + reply)

        with tempfile.TemporaryDirectory(dir='/tmp') as tmp, \
             running(ThreadingHTTPServer(('127.0.0.1', 0), API)) as address, \
             running(socketserver.UnixStreamServer(tmp+'/helper.sock', Helper)) as path, \
             patch.object(guard, 'CLEARPATH_SOCKET', Path(path)), \
             patch.object(guard, 'controller', side_effect=AssertionError("unexpected fallback")), \
             patch.object(guard, 'online', return_value=True):
            os.chmod(path, 0o600)
            core = dict(controller='127.0.0.1:%d' % address[1], phase='running', secret=token, tun=True)
            def snap():
                result = guard.snapshot(chain, backend='clearpath')
                self.assertNotIn(token, json.dumps(result))
                return result
            # An unprivileged test user owns the mock parent. Production requires root.
            with patch.object(guard, 'ROOT_UID', os.getuid()):
                self.assertNotIn('error', snap())
                self.assertEqual(set(requests), set(endpoints))
                for obj, data in [(core, dict(phase='recovering')), (core, dict(tun=False)),
                                  (core, dict(controller="example.org:9999")),
                                  (core, dict(secret="ff"*24)), (cfg, {"mixed-port": 9999})]:
                    with patch.dict(obj,data):
                        self.assertIn('error', snap())
                endpoints['/connections']['connections'] = [
                    {'metadata':{'host':'chatgpt.com'}, 'chains':['DIRECT']}]
                self.assertIn('error', snap())
                endpoints['/connections']['connections'] = []
                endpoints['/rules']['rules'].insert(0, dict(type='DomainSuffix',payload='openai.com',proxy='DIRECT'))
                self.assertIn('error', snap())
                os.chmod(path,0o666)
                self.assertIn('error',snap())

    def test_same_chain_different_backend_and_no_unprotected_launch(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(egress,'ROOT',Path(tmp)), \
             patch.object(egress,'POLICY',Path(tmp)/'policy'):
            chain = [guard.GROUP, 'leaf']
            egress.POLICY.write_text(json.dumps({'chain':chain}))
            self.assertEqual(egress.policy()['backend'],'lumaroute')
            egress.save(chain,'clearpath')
            self.assertEqual(egress.policy()['backend'],'clearpath')
            with patch.object(guard,'snapshot',return_value={'error':'stopped'}), \
                 patch('os.execvpe') as execute, patch('os.execv') as native, patch('subprocess.Popen') as start:
                for agent in ('claude','codex'):
                    for env in (None, {'HTTPS_PROXY':'wrong'}):
                        with self.assertRaises(ValueError):
                            egress.launch('/bin/false',[],agent=agent,env=env)
                self.assertFalse(execute.called or native.called or start.called)

    def test_direct_providers_use_system_routes_and_exact_ports(self):
        urls = ("https://gateway.example:8443/v1", "https://other.example/claude")
        self.assertEqual(gate.direct_endpoints(urls), {("gateway.example",8443), ("other.example",443)})
        for url in ("http://example.org", "https://localhost", "https://api.openai.com",
                    "https://api.anthropic.com", "https://chatgpt.com", "https://127.0.0.1"):
            with self.assertRaises(ValueError):
                gate.direct_endpoints(url)
        for ip in ("8.8.8.8", "192.168.100.9", "100.64.0.1", "127.0.0.1", "169.254.169.254"):
            with patch("socket.getaddrinfo",return_value=[(2,1,6,"",(ip,8443))]), patch("socket.socket") as sock:
                if ip.startswith(("127.", "169.")):
                    with self.assertRaises(OSError):
                        gate.connect_provider("gateway.example",8443)
                    sock.assert_not_called()
                else:
                    gate.connect_provider("gateway.example",8443)
                    sock.return_value.connect.assert_called_once_with((ip,8443))

    @unittest.skipUnless(sys.platform=='darwin', 'macOS sandbox')
    def test_real_child_cannot_go_direct_or_retry_when_service_disappears(self):
        requests = []
        class FakeProxy(socketserver.BaseRequestHandler):
            def handle(self):
                requests.append(self.request.recv(1024))
                self.request.sendall(b'HTTP/1.1 200 OK\r\n\r\n')

        probe = """
import socket,sys,os,urllib.parse
port=int(sys.argv[1])
try:
    socket.create_connection(('127.0.0.1',port),timeout=1)
except PermissionError:
    pass
else:
    sys.exit(11)
assert os.environ['NO_PROXY']==os.environ['no_proxy']=='localhost,127.0.0.1,::1,[::1]'
addr=urllib.parse.urlsplit(os.environ['HTTPS_PROXY'])
with socket.create_connection((addr.hostname,addr.port),timeout=2) as c:
    c.sendall(b'CONNECT example.test:443 HTTP/1.1\\r\\n\\r\\n')
    print('tunnel' if b'200' in c.recv(128) else 'rejected')
"""
        def verify():
            if stopped:
                raise ValueError('service unavailable')
        with running(socketserver.ThreadingTCPServer(('127.0.0.1',0),FakeProxy)) as address, \
             patch.object(guard,'CLEARPATH_PORT', address[1]), \
             gate.session([sys.executable,'-c',probe,str(address[1])],dict(os.environ,NO_PROXY='*'),verify) as guarded:
            for stopped in (False,True):
                result = subprocess.run(guarded[0], env=guarded[1],timeout=6,capture_output=True,text=True)
                self.assertEqual(result.returncode,0,result.stderr)
                self.assertEqual(result.stdout.strip(),'rejected' if stopped else 'tunnel')
        self.assertEqual(len(requests),1)


class HTTPMCPTests(unittest.TestCase):
    def test_only_configured_private_mcp_endpoint(self):
        for url, allowed in [
            ('http://172.20.1.9:8848/mcp', True),
            ('http://172.20.1.9:8848/mcp?other', False),
            ('http://127.0.0.1:8848/mcp', False),
            ('http://8.8.8.8:8848/mcp', False),
            ('http://example.org/mcp', False),
            ('http://user@172.20.1.9:8848/mcp', False),
            ('https://172.20.1.9:8848/mcp', False),
        ]:
            with self.subTest(url=url), patch.object(gate.storage, 'local_endpoints', return_value={'mcp_url':url}):
                self.assertEqual(bool(gate.mcp_endpoint()), allowed)
        with patch.object(gate.storage, 'local_endpoints', return_value={}):
            self.assertIsNone(gate.mcp_endpoint())

    def test_mcp_through_proxy_and_fail_closed(self):
        requests = []
        checks = []
        class Proxy(socketserver.StreamRequestHandler):
            def handle(self):
                self.request.settimeout(2)
                tunnel = self.rfile.readline()
                while self.rfile.readline().strip():
                    pass
                self.wfile.write(b'HTTP/1.1 200 Connection established\r\n\r\n')
                method = self.rfile.readline()
                headers = {}
                while line := self.rfile.readline().strip():
                    key, value = line.split(b':', 1)
                    headers[key.lower()] = value.strip()
                body = self.rfile.read(int(headers.get(b'content-length', b'0')))
                requests.append((tunnel, method, headers, body))
                self.wfile.write(b'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}')

        def verify():
            checks.append(True)
            if stopped:
                raise ValueError('offline')

        def send(request):
            with socket.create_connection(address, timeout=3) as client:
                client.sendall(request)
                return client.makefile('rb').read()

        endpoint = gate.urlsplit('http://172.20.1.9:8848/mcp')
        post = (b'POST http://172.20.1.9:8848/mcp HTTP/1.1\r\nHost: 172.20.1.9:8848\r\n'
                b'Authorization: Bearer fake\r\nProxy-Authorization: fake\r\n'
                b'Content-Length: 2\r\nConnection: keep-alive\r\n\r\n{}')
        with running(socketserver.ThreadingTCPServer(('127.0.0.1',0), Proxy)) as upstream, \
             patch.object(guard, 'CLEARPATH_PORT', upstream[1]), \
             patch.object(gate, 'mcp_endpoint', return_value=endpoint), \
             gate.session([], {}, verify) as (_, env):
            address = (gate.LOOPBACK, gate.urlsplit(env['HTTP_PROXY']).port)
            stopped = False
            self.assertIn(b'200 OK', send(post))
            self.assertIn(b'200 OK', send(post.replace(b'POST ', b'GET ', 1)))
            for wrong in [post.replace(b'/mcp ', b'/other '), post.replace(b'8848', b'9999'),
                          post.replace(b'Host: 172.', b'Host: 173.'),
                          post.replace(b'Content-Length:', b'Transfer-Encoding: chunked\r\nContent-Length:'),
                          post.replace(b'Content-Length:', b'Content-Length: 2\r\nContent-Length:')]:
                self.assertNotIn(b'200 OK', send(wrong))
            stopped = True
            self.assertEqual(send(post), b'')
        self.assertEqual(len(checks), 3)
        self.assertEqual(len(requests), 2)
        tunnel, method, headers, body = requests[0]
        self.assertTrue(tunnel.startswith(b'CONNECT 172.20.1.9:8848 '))
        self.assertEqual(method, b'POST /mcp HTTP/1.1\r\n')
        self.assertEqual(headers[b'authorization'], b'Bearer fake')
        self.assertNotIn(b'proxy-authorization', headers)
        self.assertEqual(headers[b'connection'], b'close')
        self.assertEqual(body, b'{}')


class DevelopmentLoopbackTests(unittest.TestCase):
    def test_deny_existing_and_reserved_ports_and_fallback(self):
        with patch.object(gate, 'listening_ports', return_value={55111, 55112}):
            prof = gate.sandbox_profile(55111, True)
            self.assertIn('localhost:*', prof)
            for port in (55112, 7890, 7893, 9090):
                self.assertIn(f'(deny network-outbound (remote tcp "localhost:{port}"))', prof)
            self.assertNotIn('localhost:55111', prof)
        for result in (set(), {55112}, set(range(1, 1100)) | {55111}):
            with patch.object(gate,'listening_ports',return_value=result):
                self.assertEqual(gate.sandbox_profile(55111, True), gate.sandbox_profile(55111, False))
        with patch.object(gate,'listening_ports',side_effect=OSError):
            self.assertEqual(gate.sandbox_profile(55111, True), gate.sandbox_profile(55111, False))

    def test_netstat_parser_dual_stack(self):
        output = (b"tcp4 0 0 127.0.0.1.9999 *.* LISTEN\n"
                  b"tcp6 0 0 ::1.55000 *.* LISTEN\n"
                  b"tcp46 0 0 *.4500 *.* LISTEN\n"
                  b"tcp4 0 0 127.0.0.1.4321 127.0.0.1.55000 ESTABLISHED\n")
        with patch.object(subprocess, "check_output", return_value=output):
            self.assertEqual(gate.listening_ports(), {9999, 55000, 4500})

    def test_strict_mode_and_proxy_environment(self):
        for setting in ('0', 'invalid', '1'):
            with patch.object(gate, 'listening_ports', return_value={55111}):
                cmd, env = gate.restricted([], dict(NO_PROXY='*', no_proxy='example.org',
                    AI_ROUTE_LOOPBACK=setting, https_proxy='http://example.org:1234'),55111)
            self.assertEqual('localhost:*' in cmd[2], setting=='1')
            self.assertEqual(env['no_proxy'], env['NO_PROXY'])
            self.assertEqual(env['no_proxy'], gate.LOCAL_NAMES if setting=='1' else '')
            for key in ('http_proxy','HTTPS_PROXY','ALL_PROXY','all_proxy'):
                self.assertEqual(env[key], 'http://127.0.0.1:55111')

    def test_gate_rejects_loopback_connect_requests(self):
        with gate.session([], {}, lambda: self.fail("loopback sent to controller")) as (_,env):
            port = gate.urlsplit(env['HTTP_PROXY']).port
            for host in ('localhost', 'LOCALHOST.', 'dev.localhost', '127.0.0.1','127.1','0.0.0.0'):
                with socket.create_connection((gate.LOOPBACK,port),timeout=2) as client:
                    client.sendall(f'CONNECT {host}:7890 HTTP/1.1\r\n\r\n'.encode())
                    self.assertEqual(client.recv(64), b'')

    @unittest.skipUnless(sys.platform=='darwin', 'macOS sandbox')
    def test_child_loopback_fixtures_and_existing_services(self):
        probe = r"""
import socket,sys,subprocess,errno,os
enabled = sys.argv[1]=='1'
for family,host in ((socket.AF_INET,'127.0.0.1'),(socket.AF_INET6,'::1')):
    for port in (int(sys.argv[2]),7890,7893,9090):
        with socket.socket(family) as c:
            c.settimeout(1)
            assert c.connect_ex((host,port))==errno.EPERM, (host,port)
    with socket.socket(family) as server:
        server.bind((host,0))
        server.listen()
        addr = server.getsockname()
        with socket.socket(family) as c:
            c.settimeout(1)
            assert c.connect_ex(addr)==(0 if enabled else errno.EPERM), addr
        if enabled:
            command='import socket,sys; socket.create_connection((sys.argv[1],int(sys.argv[2])),timeout=1).close()'
            subprocess.run([sys.executable,'-c',command,host,str(addr[1])],check=True)
"""
        with socket.socket() as other:
            other.bind((gate.LOOPBACK,0))
            other.listen()
            for router,setting in ((False,'1'), (True,'1'), (False,'0')):
                command = [sys.executable,'-c',probe,setting,str(other.getsockname()[1])]
                with gate.session(command,dict(os.environ,AI_ROUTE_LOOPBACK=setting),
                                  lambda:None,router=router) as (cmd,env):
                    result=subprocess.run(cmd,env=env,capture_output=True,text=True,timeout=10)
                    self.assertEqual(result.returncode,0,result.stderr)
