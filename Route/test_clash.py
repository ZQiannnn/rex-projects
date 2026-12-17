from contextlib import closing, redirect_stdout
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch
import io
import json
import socket
import tempfile
import threading
import unittest

import clash
import controllers
import nikki
import clearpath_gate
import egress
import mihomo_guard as guard


class ClashTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for obj, key, val in [(controllers,"FILE",Path(tmp.name)/"controllers.json"),
                              (controllers,"HOME",Path(tmp.name)),(nikki,"FILE",Path(tmp.name)/"nikki.json"),
                              (guard,"CLEARPATH_SOCKET",Path(tmp.name)/"helper.sock"),(clash,"FILE",Path(tmp.name)/"clash.json"),
                              (egress,"POLICY",Path(tmp.name)/"policy")]:
            ctx = patch.object(obj,key,val)
            ctx.start()
            self.addCleanup(ctx.stop)
        ctx = patch.object(guard,"online",return_value=True)
        ctx.start()
        self.addCleanup(ctx.stop)
        self.chain = ["AI group","Node"]
        self.data = {
            "/proxies":{"proxies":{"AI group":{"type":"Selector","now":"Node","all":["Node"]},
                                   "Node":{"type":"Vmess"}}},
            "/rules":{"rules":[{"type":"Domain","payload":h,"proxy":"AI group"} for h in guard.AI_TARGETS]},
            "/connections":{"connections":None}
        }
        test = self
        self.proxy_auth = None
        self.calls = []

        class Handler(BaseHTTPRequestHandler):
            def log_message(self,*args): pass
            def do_GET(self):
                if self.headers.get("Authorization") != "Bearer fixture":
                    self.send_error(401)
                    return
                self.send_response(200)
                self.end_headers()
                self.wfile.write(json.dumps(test.data[self.path]).encode())

            def do_CONNECT(self):
                test.calls.append(self.path)
                valid = self.headers.get("Proxy-Authorization") == test.proxy_auth
                self.send_response(200 if valid else 407)
                self.end_headers()
                if valid and self.path == "intranet.test:8080":
                    self.connection.settimeout(2)
                    test.forwarded = [self.rfile.readline()]
                    while line := self.rfile.readline().strip():
                        test.forwarded.append(line)
                    self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")

        def serve():
            server = ThreadingHTTPServer(("127.0.0.1",0),Handler)
            self.addCleanup(server.server_close)
            self.addCleanup(server.shutdown)
            threading.Thread(target=server.serve_forever,kwargs={"poll_interval":.02},daemon=True).start()
            return server.server_port
        self.fields = {"controller":f"127.0.0.1:{serve()}", "secret":"fixture"}
        self.port = serve()
        self.data["/configs"] = {"mode":"rule","mixed-port":self.port}

    def call(self, action):
        out = io.StringIO()
        args = ["egress",action]+([json.dumps(self.chain)] if action=="trust" else [])
        with patch("sys.argv", args+["--client","clash","--credentials-stdin"]), \
             patch("sys.stdin",io.StringIO(json.dumps(self.fields))),redirect_stdout(out):
            egress.main()
        self.assertNotIn("fixture",out.getvalue())
        return json.loads(out.getvalue())

    def test_discover_trust_and_pin(self):
        egress.save([guard.GROUP,"Home"],"nikki")
        original = egress.POLICY.read_bytes()
        self.assertEqual(self.call("probe")["proxy_port"],self.port)
        self.assertEqual(egress.POLICY.read_bytes(),original)
        self.assertFalse(clash.FILE.exists())
        self.call("trust")
        self.assertEqual(egress.policy()["backend"],"clash")
        self.assertEqual(clash.FILE.stat().st_mode & 0o777,0o600)
        self.assertNotIn("fixture",egress.POLICY.read_text())
        self.assertEqual(egress.check(self.chain,"clash"),self.chain)
        with closing(clearpath_gate.open_tunnel("example.invalid",443,clash.credentials())):
            self.assertEqual(self.calls[-1],"example.invalid:443")
        self.data["/configs"]["mixed-port"] = 1
        with self.assertRaises(ValueError): egress.check(self.chain,"clash")

    def test_auth_and_http_port(self):
        self.data["/configs"]={"mode":"rule","port":self.port}
        self.proxy_auth = "Basic YTpi"
        with self.assertRaisesRegex(ValueError,"代理要求认证"): self.call("probe")
        self.fields.update(username="a",password="b")
        self.assertEqual(self.call("probe")["chain"],self.chain)
        self.fields["secret"]="bad"
        with self.assertRaisesRegex(ValueError,"密钥无效"): self.call("trust")
        self.assertFalse(clash.FILE.exists())

    def test_plain_http_uses_verified_clash_tunnel(self):
        self.fields.update(username="a", password="b")
        self.proxy_auth = "Basic YTpi"
        self.call("trust")
        def verify():
            egress.check(self.chain, "clash")
        with clearpath_gate.session([], {}, verify, router=clash.credentials()) as (cmd, env):
            self.assertIn(f"localhost:{self.port}\"", cmd[2])
            address = ("127.0.0.1", int(env["AI_ROUTE_SSH_PORT"]))
            request = (b"GET http://intranet.test:8080/health?ready=1 HTTP/1.1\r\n"
                       b"Host: intranet.test:8080\r\nProxy-Authorization: ignored\r\n\r\n")
            with socket.create_connection(address, timeout=3) as client:
                client.sendall(request)
                self.assertIn(b"200 OK", client.makefile("rb").read())
            self.assertEqual(self.forwarded, [b"GET /health?ready=1 HTTP/1.1\r\n",
                                              b"host: intranet.test:8080", b"Connection: close"])
            self.data["/configs"]["mode"] = "direct"
            with socket.create_connection(address, timeout=3) as client:
                client.sendall(request)
                self.assertEqual(client.recv(1), b"")
            self.assertEqual(self.calls.count("intranet.test:8080"), 1)

    def test_invalid_address_or_policy(self):
        for host in ("8.8.8.8:9000","user:pass@localhost:9090","localhost:8080/a","localhost:99999"):
            with self.assertRaises(ValueError): clash.credentials(dict(self.fields,controller=host))
        self.data["/rules"]["rules"][0]["proxy"]="DIRECT"
        with self.assertRaises(ValueError): self.call("trust")
        self.assertEqual(self.calls,[])


    def manage(self, action, **params):
        out = io.StringIO()
        payload = json.dumps(dict(params,action=action))
        with patch("sys.argv", ["egress","controllers"]), patch("sys.stdin",io.StringIO(payload)),redirect_stdout(out):
            egress.main()
        self.assertNotIn("fixture",out.getvalue())
        return json.loads(out.getvalue())

    def test_profiles_isolated_from_active_session(self):
        egress.save([guard.GROUP,"Home"],"nikki")
        original = egress.POLICY.read_bytes()
        a = self.manage("save",name="First",**self.fields)
        b = self.manage("save",name="Second",**self.fields)
        self.assertEqual(egress.POLICY.read_bytes(),original)
        self.assertEqual(controllers.FILE.stat().st_mode & 0o777,0o600)
        self.assertFalse(clash.FILE.exists())
        self.assertEqual(self.manage("list")["current"],"nikki")
        for item in (a,b):
            result = self.manage("probe",id=item["id"])
            self.assertEqual(result["port"],self.port)
            with self.assertRaises(ValueError):
                self.manage("activate",id=item["id"],port=self.port+1,chain=self.chain)
            self.manage("activate",id=item["id"],port=self.port,chain=self.chain)
            self.assertEqual(self.manage("list")["current"],item["id"])
            self.assertEqual(egress.policy()["profile"],item["id"])
            egress.protect_new(False)
            self.assertEqual(egress.protect_new(True)["profile"],item["id"])
            self.assertEqual(egress.snapshot(egress.policy())["chain"],self.chain)
            with self.assertRaises(ValueError): self.manage("remove",id=item["id"])
        self.manage("remove",id=a["id"])
        self.assertNotIn(a["id"],controllers.profiles())
        self.data["/proxies"]["proxies"]["AI group"]["now"]="Other"
        with self.assertRaises(ValueError):
            self.manage("activate",id=b["id"],port=self.port,chain=self.chain)
        controllers.FILE.chmod(0o644)
        with self.assertRaises(ValueError): egress.policy()

    def test_local_candidates_and_recheck(self):
        controller = self.fields["controller"]
        for name, paths in controllers.CLIENTS.items():
            file = controllers.HOME / paths[0]
            file.parent.mkdir(parents=True,exist_ok=True)
            file.write_text(f'external-controller: "{controller}" # local\nsecret: \'fixture\'\n')
            rows = self.manage("list")["detected"]
            self.assertEqual([r["name"] for r in rows], [name])
            row = rows[0]
            self.assertEqual(row["address"],"http://"+controller)
            file.unlink()
        file.write_text(json.dumps({"external-controller":controller,"secret":"fixture"}))
        args = dict(name="detected",source=row["source"],controller=row["address"])
        profile = self.manage("save",**args)
        self.assertEqual(profile["chain"],self.chain)
        file.write_text("external-controller: 127.0.0.1:7\nsecret: fixture\n")
        with self.assertRaises(ValueError): self.manage("save",**args)
        file.write_text("external-controller: 192.168.1.1:9090\nsecret: fixture\n")
        self.assertEqual(self.manage("list")["detected"],[])
        file.unlink()
        file.symlink_to(controllers.FILE)
        self.assertEqual(self.manage("list")["detected"],[])
        with self.assertRaises(ValueError): controllers.prepare(dict(args,source="/tmp/other"))

    def test_flclash_rs_only_offers_import_with_controller(self):
        path = controllers.HOME / "Library/Application Support/com.follow.clash.rs/config.yaml"
        path.parent.mkdir(parents=True)
        path.write_text('mixed-port: 7890\nexternal-controller: ""\n')
        self.assertEqual(self.manage("list")["detected"], [])
        path.write_text("external-controller: 127.0.0.1:9090\n")
        rows = self.manage("list")["detected"]
        self.assertEqual([(r["name"], r["address"]) for r in rows],
                         [("FlClash RS", "http://127.0.0.1:9090")])

    def test_local_unix_controller(self):
        import socketserver
        test = self
        class Handler(BaseHTTPRequestHandler):
            def log_message(self,*args): pass
            def do_GET(self):
                if self.headers.get("Authorization"):
                    self.send_error(403)
                    return
                self.send_response(200)
                self.end_headers()
                self.wfile.write(json.dumps(test.data[self.path]).encode())
        with tempfile.TemporaryDirectory(dir="/tmp") as folder:
            path = folder+"/mihomo.sock"
            with socketserver.UnixStreamServer(path, Handler) as server:
                thread = threading.Thread(target=server.serve_forever,kwargs={"poll_interval":.02},daemon=True)
                thread.start()
                try:
                    source = controllers.CLIENTS["Clash Party"][0]
                    file = controllers.HOME / source
                    file.parent.mkdir(parents=True)
                    file.write_text(f"external-controller-unix: {path}\nsecret: fixture\n")
                    row, = self.manage("list")["detected"]
                    self.assertTrue(row["ipc"])
                    result = self.manage("save",name="local",source=source,controller=path)
                    self.assertEqual(result["chain"],self.chain)
                    self.assertEqual(self.calls,[guard.TARGET+":443"])
                finally:
                    server.shutdown()
        with self.assertRaises(OSError): controllers.load(result["id"])

    def test_router_interface_binding(self):
        with patch.object(nikki,"HOST","10.23.42.1"), patch.object(nikki,"HomeConnection") as pinned:
            clash.connection(nikki.HOST,9090,2)
            pinned.assert_called_once_with(nikki.HOST,9090,timeout=2)
            clash.tunnel("example.invalid",443,dict(self.fields,controller="http://"+nikki.HOST+":9090",
                                               proxy_port="7893",username="",password=""))
            self.assertEqual(pinned.call_args.args,(nikki.HOST,7893))
