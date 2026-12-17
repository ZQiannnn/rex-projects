import json
import os
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest.mock import patch

import pi_launch
import route


class PiTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        for ctx in [patch.object(route, "ROOT", root), patch.object(route, "CONFIG", root/"config.json"),
                    patch.object(route, "native_binary", return_value="/test/pi"),
                    patch.dict(os.environ, {"PI_CODING_AGENT_DIR":str(root), "PI_OFFLINE":"0",
                                            "NO_PROXY":"127.0.0.1","no_proxy":"127.0.0.1"})]:
            ctx.start()
            self.addCleanup(ctx.stop)
        self.config = dict(source="codex", id="rex-test", url="https://example.invalid/v1", model="", bearer=False)

    def test_local_pi_default_and_scoped_provider(self):
        with patch("egress.launch") as launch:
            route.launch_pi(["-r"])
            self.assertEqual(launch.call_args.args[1][-1], "-r")
            self.assertNotIn("REX_PI_KEY", launch.call_args.kwargs["env"])
            row = route.save_provider(dict(name="Sample", api_key="fake-secret", codex_url=self.config["url"],
                                           bypass_proxy=True))
            route.select_provider("codex", row["id"])
            route.write_json(route.CONFIG, dict(route.settings(), pi="codex"))
            route.launch_pi([])
            args, kw = launch.call_args
            self.assertEqual(kw["bypass_url"], (self.config["url"],))
            self.assertEqual(kw["env"]["REX_PI_KEY"], "fake-secret")
            self.assertNotIn("fake-secret", str(args) + kw["env"]["REX_PI_PROVIDER"])
            self.assertNotIn("fake-secret", json.dumps(route.summary()))

    def test_local_pi_resume_uses_exact_direct_endpoints_without_changing_provider(self):
        base = "https://gateway.example:8443"
        route.save_provider(dict(api_key="fixture", name="Dual", codex_url=base + "/v1", claude_url=base, bypass_proxy=True))
        route.save_provider(dict(api_key="fixture", name="Unused", codex_url="https://unused.example/v1", bypass_proxy=True))
        path = Path(os.environ["PI_CODING_AGENT_DIR"]) / "models.json"
        models = {"providers": {"openai": {"baseUrl": base + "/v1/", "apiKey": "not-exported"},
                                "anthropic": {"baseUrl": base}}}
        path.write_text(json.dumps(models))
        with patch("egress.launch") as launch:
            for args in [[], ["--session", "abc"], ["-r"]]:
                route.launch_pi(args)
                command, kw = launch.call_args
                self.assertEqual(kw["bypass_url"], (base, base + "/v1"))
                self.assertEqual(command[1][2:], args)
                self.assertNotIn("REX_PI_KEY", kw["env"])
                self.assertNotIn("REX_PI_PROVIDER", kw["env"])
                self.assertNotIn("not-exported", str(command))
        self.assertEqual(json.loads(path.read_text()), models)
        route.save_provider(dict(api_key="fixture", name="Proxy", codex_url=base + "/other", bypass_proxy=False))
        self.assertEqual(route.local_pi_direct_urls(), ())

    def test_local_pi_does_not_expand_direct_access(self):
        route.save_provider(dict(api_key="fixture", name="Allowed", codex_url="https://gateway.example:8443/v1", bypass_proxy=True))
        route.save_provider(dict(api_key="fixture", name="Protected", codex_url="https://api.openai.com/v1",
                                 claude_url="https://api.anthropic.com", bypass_proxy=True))
        route.save_provider(dict(api_key="fixture", name="Proxy", codex_url="https://proxy.example/v1", bypass_proxy=False))
        path = Path(os.environ["PI_CODING_AGENT_DIR"]) / "models.json"
        for url in ["https://gateway.example/v1", "https://gateway.example:8443/other",
                    "https://other.example:8443/v1", "http://gateway.example:8443/v1",
                    "https://api.openai.com/v1", "https://api.anthropic.com", "https://proxy.example/v1"]:
            path.write_text(json.dumps({"providers": {"custom": {"baseUrl": url}}}))
            self.assertEqual(route.local_pi_direct_urls(), (), url)
        for raw in ["{", "[]", '{"providers": []}', '{"providers": {"p": null}}']:
            path.write_text(raw)
            self.assertEqual(route.local_pi_direct_urls(), ())

    def test_pi_proxy_warning_is_scoped_and_preserves_options(self):
        quiet = "--disable-warning=UNDICI-EHPA"
        existing = '--max-old-space-size=4096 --require="/tmp/file with spaces.js"'
        with patch.dict(os.environ, {"NODE_OPTIONS": existing}), patch("egress.launch") as launch:
            for args in ([], ["--session", "abc"], ["-r"]):
                route.launch_pi(args)
                env = launch.call_args.kwargs["env"]
                self.assertEqual(env["NODE_USE_ENV_PROXY"], "1")
                self.assertEqual(env["NODE_OPTIONS"], existing + " " + quiet)
                self.assertEqual(os.environ["NODE_OPTIONS"], existing)
            os.environ["NODE_OPTIONS"] = quiet
            route.launch_pi([])
            self.assertEqual(launch.call_args.kwargs["env"]["NODE_OPTIONS"], quiet)

    def test_discovery(self):
        seen = []
        class Models(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_GET(self):
                seen.append((self.path, self.headers.get("authorization"), self.headers.get("x-api-key")))
                if self.path.startswith("/redirect"):
                    self.send_response(302)
                    self.send_header("Location", "/wrong")
                    self.end_headers()
                    return
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b'{"data":[{"id":"chat-a"},{"id":"chat-a"},{"id":"text-embedding-3"},'
                                 b'{"id":"--invalid"},{"id":"chat-b"}]}')
        server = HTTPServer(("127.0.0.1",0), Models)
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        url = "http://127.0.0.1:" + str(server.server_port)
        for source, suffix, bearer in [("codex","/v1",False), ("claude","",False), ("claude","/v1",True)]:
            self.config.update(source=source,url=url+suffix,bearer=bearer)
            sources = [self.config]
            flags = pi_launch.prepare(sources, "demo", [])
            self.assertEqual(sources[0]["models"], ["chat-a","chat-b"])
            self.assertEqual(flags[-1],"chat-a")
        self.assertEqual(seen,[("/v1/models","Bearer demo",None),("/v1/models",None,"demo"),
                               ("/v1/models","Bearer demo",None)])
        self.config.update(url=url+"/redirect", model="pinned")
        flags = pi_launch.prepare([self.config], "demo", [])
        self.assertEqual(flags[-1],"pinned")
        self.assertEqual(len(seen),4)

    def test_shared_models_and_removed_default(self):
        shared = ["claude-a", "gpt-b", "codex-c", "vendor/claude-d", "unknown"]
        for reverse in (False, True):
            sources = [dict(self.config, model="deleted"),
                       dict(self.config, source="claude", id="rex-messages", model="claude-a")]
            if reverse:
                sources.reverse()
            with patch.object(pi_launch, "discover", side_effect=lambda s, k: shared + [s["source"]+"-only"]):
                flags = pi_launch.prepare(sources, "demo", [])
            models = {s["source"]: s["models"] for s in sources}
            self.assertEqual(models["claude"], ["claude-a", "vendor/claude-d", "claude-only"])
            self.assertEqual(models["codex"], ["gpt-b", "codex-c", "unknown", "codex-only"])
            self.assertEqual(flags[-3:], ["rex-messages", "--model", "claude-a"])
            self.assertNotIn("deleted", flags)

    def test_catalog_refresh_and_single_protocol(self):
        self.config.update(model="gpt-old")
        with patch.object(pi_launch, "discover", side_effect=[["gpt-old"], ["claude-new"], []]):
            for model in ["gpt-old", "claude-new"]:
                sources = [self.config]
                flags = pi_launch.prepare(sources, "demo", [])
                self.assertEqual(sources[0]["models"], [model])
                self.assertEqual(flags[-1], model)
            with self.assertRaises(ValueError):
                pi_launch.prepare([self.config], "demo", [])

    def test_no_silent_provider_fallback(self):
        with self.assertRaises(ValueError):
            pi_launch.prepare([self.config],"demo",["--offline"])
        self.config.update(model="fixed")
        args = pi_launch.prepare([self.config],"demo",["--offline","--model","a/b"])
        self.assertEqual(args.count("--model"),1)
        self.assertEqual(args[-1],"a/b")


    def test_independent_provider_and_two_paths(self):
        row = route.save_provider(dict(name="Dual", api_key="fake", codex_url="https://a.example/v1",
                                       claude_url="https://b.example",bypass_proxy=True))
        other = route.save_provider(dict(name="Single", api_key="other", codex_url="https://c.example/v1"))
        route.select_provider("pi", row["id"])
        route.select_provider("codex", other["id"])
        self.assertEqual(route.provider_list()["selected_providers"]["pi"],row["id"])
        with self.assertRaises(ValueError):
            route.delete_provider(row["id"])
        with patch("egress.launch") as launch:
            route.launch_pi([])
            kw = launch.call_args.kwargs
            self.assertEqual(kw["bypass_url"], ("https://a.example/v1","https://b.example"))
            self.assertEqual(kw["env"]["REX_PI_KEY"],"fake")
            sources = json.loads(kw["env"]["REX_PI_PROVIDER"])
            self.assertEqual([s["source"] for s in sources],["codex","claude"])
            with patch.object(pi_launch, "discover", side_effect=lambda source,key: ["m"] if source["source"]=="claude" else []):
                flags = pi_launch.prepare(sources,"fake",[])
                self.assertEqual(len(sources),1)
                self.assertIn("rex-claude-"+row["id"],flags)

    def test_nested_direct_endpoints_require_exact_selection(self):
        import session_tools as tools
        urls = ("https://a.example/v1","https://b.example")
        self.assertNotEqual(tools.proof("pi",urls),tools.proof("pi",urls[::-1]))
        self.assertEqual(tools.proof("codex",urls[0]),tools.proof("codex",urls[:1]))
