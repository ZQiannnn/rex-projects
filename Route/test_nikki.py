from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch, MagicMock

import clearpath_gate as gate
import egress
import mihomo_guard as guard
import nikki


class NikkiTests(unittest.TestCase):
    def setUp(self):
        self.chain = [guard.GROUP, "Home"]
        self.auth = dict(secret="test-ctrl", username="test-user", password="test-pass")
        self.api = {
            "configs": {"mode": "rule", "tun": {"enable": False}, "allow-lan": True,
                        "mixed-port": 7893},
            "proxies": {"proxies": {
                guard.GROUP: {"type":"Selector", "all":["Home"], "now":"Home"},
                "Home": {"type":"AnyTLS"}}},
            "rules": {"rules":[{"type":"RuleSet","payload":guard.RULE_SET,"proxy":guard.GROUP}]},
            "providers/rules": {"providers":{guard.RULE_SET:{"ruleCount":8}}},
            "connections": {"connections":[]},
        }
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        for ctx in (patch.object(nikki,'HOST','10.23.42.1'),patch.object(nikki,'FILE',root/'nikki.json'), patch.object(egress,'POLICY',root/'policy'),
                    patch.object(guard,'online',return_value=True), patch.object(guard,'Controller',
                    side_effect=AssertionError('local backend contacted'))):
            ctx.start()
            self.addCleanup(ctx.stop)
        self.requests = []
        api, requests = self.api, self.requests
        class FakeController(nikki.Controller):
            def request(self, method, path, headers):
                requests.append((method, path, headers))
                self.endpoint = path[1:]
                self.source = '10.23.42.7'
            def getresponse(self):
                response = MagicMock(status=200)
                response.read.return_value = json.dumps(api[self.endpoint]).encode()
                return response
        controller = patch.object(nikki, "Controller", FakeController)
        controller.start()
        self.addCleanup(controller.stop)

    def test_router_without_tun_and_only_own_connections(self):
        flows = self.api["connections"]["connections"]
        flows.extend([dict(metadata={"host":guard.TARGET,"sourceIP":"10.23.42.9"},chains=["DIRECT"]),
                      dict(metadata={"host":"api.openai.com","sourceIP":"10.23.42.7"},chains=self.chain[::-1])])
        state = nikki.snapshot(self.chain,self.auth)
        self.assertNotIn('error',state)
        self.assertEqual(state['active'],1)
        self.assertTrue(all(m=="GET" and h=={'Authorization':'Bearer test-ctrl'} for m,_,h in self.requests))
        flows[1]['chains'] = ['DIRECT']
        self.assertIn('error',nikki.snapshot(self.chain,self.auth))

    def test_invalid_config_and_drift_fail_closed(self):
        for change in ({'mixed-port':7890},{'mode':'direct'},{'allow-lan':False}):
            with patch.dict(self.api['configs'], change):
                self.assertIn('error',nikki.snapshot(self.chain,self.auth))
        self.assertIn('error',nikki.snapshot([guard.GROUP,'other'],self.auth))
        self.assertIn('error',nikki.snapshot())
        self.assertFalse(nikki.FILE.exists())

    def test_probe_does_not_switch_and_trust_revalidates(self):
        egress.save([guard.GROUP,'local'],'clearpath')
        original = egress.POLICY.read_bytes()
        def run(action):
            out = io.StringIO()
            args = ['egress',action] + ([json.dumps(self.chain)] if action=='trust' else [])
            with patch('sys.argv',args+['--client','nikki','--credentials-stdin']), \
                    patch('sys.stdin',io.StringIO(json.dumps(self.auth))),redirect_stdout(out):
                egress.main()
            self.assertNotIn('test-',out.getvalue())
            return json.loads(out.getvalue())
        with patch.object(nikki,'tunnel') as connect:
            self.assertEqual(run('probe')['chain'],self.chain)
            self.assertEqual(egress.POLICY.read_bytes(),original)
            self.assertFalse(nikki.FILE.exists())
            connect.side_effect=ValueError("407")
            with self.assertRaises(ValueError):run('trust')
            self.assertFalse(nikki.FILE.exists())
            self.assertEqual(egress.POLICY.read_bytes(),original)
            connect.side_effect=None
            run('trust')
        self.assertEqual(egress.policy(),{'backend':'nikki','chain':self.chain})
        self.assertEqual(nikki.FILE.stat().st_mode & 0o777,0o600)
        self.assertNotIn('test-',egress.POLICY.read_text())
        self.assertEqual(egress.snapshot(egress.policy())['chain'],self.chain)
        os.chmod(nikki.FILE,0o644)
        self.assertIn('error',egress.snapshot(egress.policy()))

    def test_no_proxy_fallback_and_auth_separation(self):
        with patch.object(nikki,'HomeConnection') as proxy:
            proxy.return_value.connect.side_effect=OSError('407 rejected')
            with self.assertRaisesRegex(ValueError,'认证失败'):
                nikki.tunnel(guard.TARGET,443,self.auth)
            args=proxy.return_value.set_tunnel.call_args.args
            self.assertTrue(args[2]['Proxy-Authorization'].startswith('Basic '))
            self.assertNotIn('Authorization',args[2])
        with patch.object(nikki,'tunnel',side_effect=ValueError('offline')), \
                patch('http.client.HTTPConnection', side_effect=AssertionError('local fallback')):
            with self.assertRaises(ValueError):gate.open_tunnel('example.org',443,True)

    def test_home_lan_required(self):
        for ip,allowed in [('10.23.42.7',True),('192.168.1.10',False)]:
            with patch('subprocess.check_output',side_effect=[b'interface: en0',b'inet '+ip.encode()+b' netmask']), \
                    patch('socket.if_nametoindex',return_value=4):
                if allowed:self.assertEqual(nikki.home_interface(),4)
                else:
                    with self.assertRaises(ValueError):nikki.home_interface()

    def test_real_gate_routes_both_protocols_to_router_only(self):
        import socket
        import socketserver
        from urllib.parse import urlsplit
        from test_clearpath import running
        received = []
        class Proxy(socketserver.StreamRequestHandler):
            def handle(self):
                self.request.settimeout(2)
                header = []
                while line := self.rfile.readline().strip():
                    header.append(line)
                self.wfile.write(b'HTTP/1.1 200 OK\r\n\r\n')
                if b':443 ' in header[0]:
                    received.append((header, self.rfile.read(4)))
                    self.wfile.write(b'pong')
                else:
                    message = self.rfile.readline()
                    while self.rfile.readline().strip():
                        pass
                    received.append((header, message + self.rfile.read(2)))
                    self.wfile.write(b'HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n')

        def verify():
            if stopped:
                raise ValueError('offline')
        # Only replace the physical interface binding. Exercise the real proxy
        # CONNECT handshake and the gate used by protected child processes.
        with running(socketserver.ThreadingTCPServer(('127.0.0.1',0),Proxy)) as address, \
                patch.object(nikki, 'HOST', address[0]),patch.object(nikki, 'MIXED_PORT', address[1]), \
                patch.object(nikki.HomeConnection, 'connect', nikki.http.client.HTTPConnection.connect), \
                patch.object(nikki, 'credentials', return_value=self.auth), \
                patch.object(gate, 'mcp_endpoint',return_value=urlsplit('http://172.20.1.9:8848/mcp')), \
                gate.session([], {}, verify, router=True) as (_,env):
            stopped = False
            port = urlsplit(env['HTTP_PROXY']).port
            for request, expected in [
                (b'CONNECT api.openai.com:443 HTTP/1.1\r\n\r\nping',b'pong'),
                (b'POST http://172.20.1.9:8848/mcp HTTP/1.1\r\nHost: 172.20.1.9:8848\r\nContent-Length: 2\r\n\r\n{}',b'401')]:
                with socket.create_connection((gate.LOOPBACK,port), timeout=3) as client:
                    client.sendall(request)
                    self.assertIn(expected,client.makefile('rb').read())
            stopped = True
            with socket.create_connection((gate.LOOPBACK,port), timeout=3) as client:
                client.sendall(request)
                self.assertEqual(client.recv(1),b'')
        self.assertEqual(len(received),2)
        for headers,_ in received:
            self.assertTrue(any(x.startswith(b'Proxy-Authorization: Basic ') for x in headers))
            self.assertNotIn(b'test-ctrl',b''.join(headers))
        self.assertEqual(received[0][1],b'ping')
        self.assertEqual(received[1][1],b'POST /mcp HTTP/1.1\r\n{}')
