"""Read project-scoped metadata on the Mac that owns the sessions."""
import base64
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import time
import uuid

home = Path.home()
live_only = sys.argv[1:] == ["live"]
catalog = home / "Library/Application Support/Rex Projects/catalog.json"
paths = set() if live_only else {p["path"] for p in json.loads(catalog.read_text())["projects"]}
rows, live = {}, {}


def headline(raw):
    if isinstance(raw, str) and raw.strip():
        text = raw.strip().splitlines()[0][:120]
        if not text.startswith("<"):
            return text


def add(agent, sid, path, title, updated):
    if path not in paths or not title or not sid:
        return
    sid = str(uuid.UUID(sid))
    if sid not in rows or rows[sid]["updated"] < updated:
        rows[sid] = dict(agent=agent, id=sid, path=path, title=title, updated=updated)


def register(agent, pid, sid):
    key = f"{agent}:{os.getpgid(pid)}"
    live.setdefault(key, set()).add(str(uuid.UUID(sid)))


if not live_only:
    try:
        db = sqlite3.connect((home / ".codex/state_5.sqlite").as_uri() + "?mode=ro", uri=True, timeout=1)
        for column in ["coalesce(nullif(name,''),title)", "title"]:
            try:
                data = db.execute(f"select id,cwd,substr({column},1,240),updated_at from threads "
                                  "where archived=0 and source in ('cli','vscode')")
                break
            except sqlite3.OperationalError:
                data = ()
        for sid, path, title, updated in data:
            try:
                add("Codex", sid, path, headline(title), float(updated))
            except (ValueError, TypeError):
                continue
        db.close()
    except sqlite3.Error:
        pass

for agent, folder in (("Claude", ".claude/sessions"), ("Pi", "Library/Application Support/Rex Projects/Pi/sessions")):
    for f in (home / folder).glob("*.json"):
        try:
            if f.is_symlink() or not f.is_file() or f.stat().st_size > 262144:
                continue
            entry = json.loads(f.read_bytes())
            if entry["pid"] == int(f.stem) and entry["pid"] > 0:
                register(agent, entry["pid"], entry["sessionId"])
        except (OSError, KeyError, TypeError, ValueError, AttributeError, OverflowError):
            pass

locks = home / ".codex/thread-writer-locks"
if locks.is_dir():
    try:
        lines = subprocess.run(["/usr/sbin/lsof", "-nP", "-Fpn", "+d", str(locks)],
                               capture_output=True, timeout=2).stdout.decode(errors="replace")
        for line in lines.splitlines():
            if line.startswith("p"):
                pid = int(line[1:])
            elif line.startswith("n") and line.endswith(".lock"):
                try:
                    register("Codex", pid, Path(line[1:]).stem)
                except (OSError, ValueError):
                    pass
    except (OSError, subprocess.TimeoutExpired):
        pass


def transcript(file, agent):
    if file.is_symlink() or not file.is_file():
        return
    info = file.stat()
    with file.open("rb") as stream:
        raw = stream.read(65536)
        if info.st_size > 65536:
            stream.seek(max(65536, info.st_size - 65536))
            raw += (b"\n" if info.st_size > 131072 else b"") + stream.read(65536)
    sid = path = prompt = generated = name = None
    for line in raw.splitlines():
        try:
            obj = json.loads(line)
        except ValueError:
            continue
        if not isinstance(obj, dict):
            continue
        kind = obj.get("type")
        if agent == "Claude" and kind == "user" and not path:
            path, sid = obj.get("cwd"), obj.get("sessionId")
        if agent == "Pi" and kind == "session":
            path, sid = obj.get("cwd"), obj.get("id")
        if path and path not in paths:
            return
        if kind in ("session_info", "custom-title"):
            name = headline(obj.get("name") or obj.get("customTitle"))
        if kind == "ai-title":
            generated = headline(obj.get("aiTitle"))
        msg = obj.get("message")
        if (not prompt and kind in ("user", "message") and not obj.get("isMeta")
                and isinstance(msg, dict) and msg.get("role") == "user"):
            text = msg.get("content")
            if isinstance(text, list):
                text = next((p.get("text") for p in text if isinstance(p, dict) and p.get("type") == "text"), None)
            prompt = headline(text)
    add(agent, sid, path, name or generated or prompt, info.st_mtime)


if not live_only:
    for agent, folder in (("Claude", ".claude/projects"), ("Pi", ".pi/agent/sessions")):
        for file in (home / folder).glob("*/*.jsonl"):
            try:
                if not file.parent.is_symlink():
                    transcript(file, agent)
            except (OSError, ValueError, TypeError, AttributeError):
                continue

# An unplaced Rex terminal is the transport. Never emit raw transcript text or
# terminal escape codes. Keep it alive briefly so a slow client can read it.
result = {"live": {k: next(iter(v)) for k, v in live.items() if len(v) == 1},
          "rows": sorted(rows.values(), key=lambda item: -item["updated"])}
encoded = json.dumps(result, ensure_ascii=False, separators=(",", ":")).encode()
print("RXH1:" + base64.b64encode(encoded).decode() + ":END", flush=True)
time.sleep(5)
