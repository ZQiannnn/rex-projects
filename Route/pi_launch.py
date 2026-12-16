"""Discover chat models inside the same egress session as the local Pi process."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import ssl
import subprocess
import sys
from http.client import HTTPException
from urllib.error import HTTPError
from urllib.request import build_opener, HTTPSHandler, HTTPRedirectHandler, Request


class StayOnEndpoint(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def discover(config, key):
    anthropic = config["source"] == "claude"
    url = config["url"].rstrip("/")
    if anthropic and not url.endswith("/v1"):
        url += "/v1"
    headers = {"Accept": "application/json"}
    if anthropic:
        headers["anthropic-version"] = "2023-06-01"
    if anthropic and not config["bearer"]:
        headers["x-api-key"] = key
    else:
        headers["Authorization"] = "Bearer " + key
    ctx = ssl.create_default_context()
    if sys.platform == "darwin" and not ctx.get_ca_certs():
        ctx.load_verify_locations("/etc/ssl/cert.pem")
    opener = build_opener(StayOnEndpoint(), HTTPSHandler(context=ctx))
    with opener.open(Request(url + "/models", headers=headers), timeout=4) as response:
        raw = response.read(2_000_001)
    if len(raw) > 2_000_000:
        return []
    rows = json.loads(raw)
    if isinstance(rows, dict):
        rows = rows.get("data", rows.get("models", []))
    if not isinstance(rows, list):
        return []
    ids = []
    for row in rows:
        model = row.get("id") if isinstance(row, dict) else row
        if not isinstance(model, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:/+-]{0,199}", model):
            continue
        if re.search(r"(?:^|[-/_.])(embedding[s]?|moderation|tts|whisper|image|dall-e|realtime|transcribe|audio)(?:$|[-/_.])", model, re.I):
            continue
        if model not in ids:
            ids.append(model)
        if len(ids) == 512:
            break
    return ids


def load_models(config, key, args):
    if "--offline" not in args and os.getenv("PI_OFFLINE") != "1":
        try:
            return dict(config, models=discover(config, key))
        except HTTPError as error:
            error.close()
        except (OSError, ValueError, HTTPException):
            pass
    # A successful catalog is authoritative, even if a saved default was removed.
    return dict(config, models=[config["model"]] if config["model"] else [])


def assign_models(catalogs):
    # Prefer the native protocol only for shared IDs. Keep endpoint-exclusive IDs.
    owners = {}
    for source in catalogs:
        for model in source["models"]:
            family = model.rsplit("/", 1)[-1].lower()
            preferred = "claude" if family.startswith("claude-") else "codex"
            if model not in owners or source["source"] == preferred:
                owners[model] = source
    for source in catalogs:
        source["models"] = [m for m in source["models"] if owners[m] is source]
        if source["model"] not in source["models"]:
            source["model"] = ""


def prepare(sources, key, args):
    with ThreadPoolExecutor(max_workers=2) as pool:
        loaded = list(pool.map(lambda source: load_models(source, key, args), sources))
    if not any(source["models"] for source in loaded):
        raise ValueError("Pi could not load models. Set a model in Rex Projects → Providers or choose Pi settings.")
    for source in loaded:
        if not source["models"]:
            print(f"Pi: {source['source']} model list unavailable. Using the other endpoint.", file=sys.stderr)
    assign_models(loaded)
    sources[:] = [source for source in loaded if source["models"]]
    settings = Path(os.getenv("PI_CODING_AGENT_DIR") or Path.home()/".pi/agent") / "settings.json"
    try:
        preferences = json.loads(settings.read_text())
        preferred = preferences.get("defaultModel")
        provider = preferences.get("defaultProvider")
    except (OSError, ValueError, AttributeError):
        preferred = provider = None
    flags = ["-e", str(Path(__file__).with_name("pi-provider.mjs"))]
    options = args[:args.index("--")] if "--" in args else args
    if not any(opt == "--models" or opt.startswith("--models=") for opt in options):
        # Keep Ctrl+P on the two newly registered catalogs even when Pi has saved filters.
        flags += ["--models", ",".join(s["id"] + "/**" for s in sources)]
    if not any(opt in ("--model", "--provider", "-c", "-r", "--continue", "--resume", "--session", "--fork")
               or opt.startswith(("--model=", "--provider=")) for opt in options):
        # Prefer explicit provider defaults, then Pi's preferred model and protocol.
        matches = [s for s in sources if preferred in s["models"]]
        config = next((s for s in sources if s["model"]), None)
        if not config:
            config = next((s for s in matches if provider in (s["id"], "anthropic" if s["source"] == "claude" else "openai")),
                          (matches or sources)[0])
        model = config["model"] or (preferred if preferred in config["models"] else config["models"][0])
        flags += ["--provider", config["id"], "--model", model]
    return flags + args


if __name__ == "__main__":
    data = json.loads(os.environ["REX_PI_PROVIDER"])
    try:
        flags = prepare(data, os.environ["REX_PI_KEY"], sys.argv[2:])
    except ValueError as error:
        sys.exit(str(error))
    os.environ["REX_PI_PROVIDER"] = json.dumps(data)
    # Pi lists every provider before session_start, ignoring --models. Keep its
    # native search and columns, but restrict the printed rows to this launch.
    options = flags[:flags.index("--")] if "--" in flags else flags
    if "--list-models" in options:
        result = subprocess.run([sys.argv[1], *flags], stdout=subprocess.PIPE, text=True)
        ids = {source["id"] for source in data}
        lines = result.stdout.splitlines()
        if lines and lines[0].startswith("provider "):
            rows = [line for line in lines[1:] if line.partition(" ")[0] in ids]
            print("\n".join([lines[0], *rows]) if rows else "No matching models for this provider.")
        else:
            print(result.stdout, end="")
        sys.exit(result.returncode)
    os.execv(sys.argv[1], [sys.argv[1], *flags])
