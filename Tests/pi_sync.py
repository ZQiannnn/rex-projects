"""Exercise both protocols with the installed Pi and a disposable local model catalog."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

resources = Path(sys.argv[1]).resolve() / "Contents/Resources"
seen = []
requests = []


class Catalog(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        # Stop at the loopback API boundary after checking Pi's wire protocol.
        requests.append((self.path.split("?")[0], self.headers.get("Authorization"), self.headers.get("x-api-key")))
        self.send_response(400)
        self.send_header("Content-Type","application/json")
        self.end_headers()
        self.wfile.write(b'{"error":{"message":"local-test-stop","type":"invalid_request_error"}}')

    def do_GET(self):
        assert self.path == "/v1/models"
        seen.append((self.headers.get("Authorization"), self.headers.get("x-api-key")))
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"data":[{"id":"gpt-qa"},{"id":"claude-qa"},{"id":"text-embedding-3"}]}')


with tempfile.TemporaryDirectory(prefix="rex-pi-") as home, HTTPServer(("127.0.0.1",0), Catalog) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = {"HOME":home, "PATH":"/usr/local/bin:/opt/homebrew/bin:/bin:/usr/bin:/usr/sbin:/sbin",
           "PI_CODING_AGENT_DIR":home+"/agent", "LANG":"en_US.UTF-8",
           "ANTHROPIC_API_KEY":"qa-only", "OPENAI_API_KEY":"qa-only"}
    url = f"http://127.0.0.1:{server.server_port}"
    provider = dict(name="Test provider", api_key="test-key", claude_url=url, codex_url=url+"/v1")

    def run(tool, *args, data=None):
        proc = subprocess.run([resources/"Route"/tool, *args], cwd=home, env=env, text=True, timeout=15,
                              input=json.dumps(data), capture_output=True)
        assert proc.returncode == 0, (proc.stderr[:300], proc.stdout[:300])
        assert "test-key" not in proc.stdout + proc.stderr
        return proc.stdout

    row = json.loads(run("ai-route","providers","save",data=provider))
    run("ai-route","providers","select","pi",row["id"])
    options = ["--no-extensions","--no-mcp","--no-skills","--no-session","--no-context-files"]
    listing = run("pi-auto", *options, "--list-models")
    assert len(listing.strip().splitlines()) == 3, listing[:160]
    rpc = run("pi-auto", *options, "--mode", "rpc", data={"type":"get_available_models"})
    models = next(json.loads(line)["data"]["models"] for line in rpc.splitlines() if "get_available_models" in line)
    assert sorted(m["id"] for m in models) == ["claude-qa", "gpt-qa"]
    for source, name in [("codex","gpt-qa"),("claude","claude-qa")]:
        lines = [line for line in listing.splitlines() if line.startswith(f"rex-{source}-")]
        assert len(lines) == 1 and lines[0].split()[1] == name, lines
        model = f"rex-{source}-{row['id']}/{name}"
        proc = subprocess.run([resources/"Route/pi-auto", "--no-extensions", "--no-mcp", "--no-skills",
                               "--no-context-files", "--no-session", "--no-tools", "--model", model, "-p", "test"],
                              cwd=home, env=env, capture_output=True, text=True, timeout=15)
        assert "test-key" not in proc.stdout+proc.stderr
        assert requests, (proc.returncode,proc.stderr[:160])
    server.shutdown()
    assert requests == [("/v1/responses","Bearer test-key",None),("/v1/messages",None,"test-key")], requests
    assert len(seen) == 8 and set(seen) == {("Bearer test-key",None),(None,"test-key")}
    run("ai-route","set","pi","local")
    original = run("pi-auto", *options, "--offline", "--list-models")
    assert "rex-" not in original and "openai " in original and "anthropic " in original
    assert not (Path(home)/"agent/models.json").exists()
    print("PASS Pi CLI with temporary Codex and Claude providers and live local model discovery")
