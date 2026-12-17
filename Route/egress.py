"""Client-based egress protection for sessions launched via AI Route."""
import argparse
from contextlib import closing
import json
import os
from pathlib import Path
import select
import signal
import sqlite3
import subprocess
import sys
import tempfile
import time

# route.py execs this module in a fresh interpreter inside the signed app.
sys.dont_write_bytecode = True
import mihomo_guard

import storage

ROOT = storage.HOME
POLICY = storage.config(ROOT) / "claude-lumaroute.json"
POLL = 0.5


def validate(chain, backend="lumaroute"):
    if (not isinstance(chain, list) or len(chain) < 2 or len(chain) > 16
            or (backend != "clash" and chain[0] != mihomo_guard.GROUP)
            or not all(isinstance(name, str) and name.strip() for name in chain)):
        raise ValueError("可信策略链无效")
    return chain


def policy(*, required=False, include_switch=False):
    try:
        cfg = json.loads(POLICY.read_text())
    except FileNotFoundError:
        if required:
            raise ValueError("联动配置丢失，请重新确认策略链")
        return {"chain": []}
    if cfg == {"chain": []}:
        return cfg
    if not isinstance(cfg, dict):
        raise ValueError("联动配置无效")
    backend = cfg.get("backend", "lumaroute")
    if backend not in mihomo_guard.CLIENTS:
        raise ValueError("未知联动客户端")
    result = {"chain": validate(cfg.get("chain"), backend), "backend": backend}
    # Keep the launch preference out of the policy compared by live watchers.
    if type(cfg.get("protectNew", True)) is not bool:
        raise ValueError("联动配置无效")
    if include_switch:
        result["protectNew"] = cfg.get("protectNew", True)
    if backend == "clash":
        import controllers
        profile = cfg.get("profile")
        controllers.load(profile)
        result["profile"] = profile
    return result


def save(chain, backend="lumaroute", **extra):
    POLICY.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=POLICY.parent, delete=False) as f:
        json.dump({"chain": chain, "backend": backend, **extra} if chain else {"chain": []}, f)
    os.replace(f.name, POLICY)


def protect_new(enabled):
    cfg = policy(include_switch=True)
    if not cfg["chain"]:
        raise ValueError("请先验证并确认策略链")
    if enabled:
        state = snapshot(cfg)
        if state.get("error"):
            raise ValueError(state["error"])
        if state.get("chain") != cfg["chain"]:
            raise ValueError("策略链已变化，请重新确认")
    if policy(include_switch=True) != cfg:
        raise ValueError("联动设置已变化，正在重新确认")
    cfg["protectNew"] = enabled
    save(**cfg)
    return cfg


def snapshot(cfg):
    if cfg.get("backend") == "clash":
        import clash
        import controllers
        profile = cfg.get("profile") or policy().get("profile")
        return clash.snapshot(cfg["chain"], controllers.load(profile))
    if cfg.get("backend") == "nikki":
        import nikki
        return nikki.snapshot(cfg["chain"])
    if cfg.get("backend") == "clearpath":
        return mihomo_guard.snapshot(cfg["chain"], backend="clearpath")
    return mihomo_guard.snapshot(cfg["chain"])


def verified_state(chain, backend):
    state = snapshot({"chain": chain, "backend": backend})
    if state.get("error"):
        raise ValueError(state["error"])
    validate(state["chain"], backend)
    return state


def check(chain=(), backend="lumaroute"):
    return verified_state(chain, backend)["chain"]


def history_db():
    directory = storage.state(ROOT) / "lumaroute"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    db = sqlite3.connect(directory / "history.sqlite", timeout=0.3)
    db.row_factory = sqlite3.Row
    db.execute("CREATE TABLE IF NOT EXISTS actions (id INTEGER PRIMARY KEY, at REAL, detail TEXT)")
    db.execute("CREATE TABLE IF NOT EXISTS lifecycle (id INTEGER PRIMARY KEY, at REAL, pid INTEGER, detail TEXT)")
    db.execute("CREATE TABLE IF NOT EXISTS guards (pid INTEGER PRIMARY KEY, watcher INTEGER, reason TEXT)")
    return db


def record_action(detail):
    with closing(history_db()) as db, db:
        db.execute("INSERT INTO actions(at, detail) VALUES(?,?)", (time.time(), detail))
        db.execute("DELETE FROM actions WHERE id <= (SELECT MAX(id)-10 FROM actions)")


def session_event(pid, detail, reason=None):
    # Diagnostics must not decide whether a live process is stopped.
    try:
        with closing(history_db()) as db, db:
            if reason is None:
                db.execute("DELETE FROM guards WHERE pid=?", (pid,))
            else:
                db.execute("INSERT OR REPLACE INTO guards VALUES(?,?,?)", (pid, os.getpid(), reason))
            db.execute("INSERT INTO lifecycle(at,pid,detail) VALUES(?,?,?)", (time.time(), pid, detail))
            db.execute("DELETE FROM lifecycle WHERE id <= (SELECT MAX(id)-40 FROM lifecycle)")
    except (OSError, sqlite3.Error):
        pass


def status(track=False):
    cfg = policy(include_switch=True)
    with closing(history_db()) as db:
        cfg["events"] = [dict(r) for r in db.execute("SELECT * FROM lifecycle ORDER BY id DESC LIMIT 6")]
        cfg["actions"] = [dict(r) for r in db.execute("SELECT * FROM actions ORDER BY id DESC LIMIT 2")]
        guards = list(db.execute("SELECT * FROM guards"))
    live = set(map(int, subprocess.check_output(["/bin/ps", "-U", str(os.getuid()), "-o", "pid="]).split()))
    sessions = [r for r in guards if r["pid"] in live and r["watcher"] in live]
    cfg["pids"] = sorted(r["pid"] for r in sessions)
    cfg["active"] = len(sessions)
    cfg["paused"] = [r["pid"] for r in sessions if r["reason"]]
    cfg["pauseReason"] = next((r["reason"] for r in sessions if r["reason"]), "")
    cfg["linked"] = bool(cfg["chain"])
    cfg["protectNew"] = cfg.get("protectNew", cfg["linked"])
    import controllers
    try:
        items = controllers.listing(cfg, controllers.profiles(), detect=False)["items"]
        cfg["controllers"] = [{"id": row["id"], "name": row["name"]} for row in items]
        cfg["controllerID"] = controllers.identity(cfg)
        if cfg.get("backend") == "clash":
            cfg["controllerName"] = next((row["name"] for row in items if row["id"] == cfg["profile"]), "Clash API")
    except (OSError, ValueError, KeyError):
        # A stale inactive profile must not disrupt active protection.
        cfg["controllers"] = []
    cfg["client"] = snapshot(cfg) if cfg["linked"] and (cfg["protectNew"] or sessions) else {}
    if track and len(guards) != len(sessions):
        with closing(history_db()) as db, db:
            for r in guards:
                if r not in sessions:
                    db.execute("DELETE FROM guards WHERE pid=? AND watcher=?", (r["pid"], r["watcher"]))
    return cfg


def process_birth(pid):
    result = subprocess.run(["/bin/ps", "-p", str(pid), "-o", "lstart="],
                            capture_output=True, text=True)
    return result.stdout.strip()


def watch(parent, birth=None, child=None, disconnect=None, trusted=None):
    """Only signal our own live child, launcher parent, or verified adopted session."""
    def alive():
        if child is not None:
            return child.poll() is None
        return process_birth(parent) == birth if birth else os.getppid() == parent

    if parent <= 1 or (child is not None and child.pid != parent) or not alive():
        return
    paused = False

    def pause(reason):
        nonlocal paused
        if not paused and alive():
            if disconnect:
                disconnect()
            os.kill(parent, signal.SIGSTOP)
            paused = True
            session_event(parent, "已暂停 · " + reason, reason)

    def resume():
        nonlocal paused
        if paused and alive():
            os.kill(parent, signal.SIGCONT)
            paused = False
            session_event(parent, "出口已确认 · 已继续", "")

    session_event(parent, "开始守护", "")
    try:
        with closing(select.kqueue()) as queue:
            event = select.kevent(parent, filter=select.KQ_FILTER_PROC,
                                  flags=select.KQ_EV_ADD, fflags=select.KQ_NOTE_EXIT)
            queue.control([event], 0, 0)
            while alive():
                start = time.monotonic()
                try:
                    cfg = policy(required=True)
                    if not cfg["chain"]:
                        if disconnect:
                            disconnect()
                        resume()
                        return
                    if trusted is not None and cfg != trusted:
                        raise ValueError("联动已变更，请重开会话")
                    check(cfg["chain"], cfg["backend"])
                    if cfg != policy():
                        raise ValueError("联动设置已变化，正在重新确认")
                    resume()
                except (ValueError, KeyError, TypeError, OSError, sqlite3.Error) as exc:
                    pause(str(exc) if type(exc) is ValueError else "无法确认保护状态")
                if queue.control([], 1, max(0.05, POLL - (time.monotonic() - start))):
                    break
    except ProcessLookupError:
        pass
    finally:
        session_event(parent, "已关闭守护" if alive() else "进程已结束")


def protected_codex(command, env, prefix=()):
    """Avoid macOS sandbox denial of /bin/ps during shared server startup."""
    options = command[:command.index("--")] if "--" in command else command
    if "--no-daemon" in options:
        return command
    # Probe the installed CLI inside the same sandbox, without prompt or API arguments.
    try:
        result = subprocess.run([*prefix, command[0], "--help"], env=env, timeout=5,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return command
    if result.returncode or b"--no-daemon" not in result.stdout.split():
        return command
    return [command[0], "--no-daemon", *command[1:]]


def launch(binary, args, *, agent="claude", env=None, bypass_url=None):
    command = [binary, *args]
    cfg = policy(include_switch=True)
    protect = cfg.pop("protectNew", True)
    strict = cfg.get("backend") in ("clearpath", "nikki", "clash")
    import session_tools
    if session_tools.PARENT in os.environ:
        if not strict:
            raise ValueError("父会话联动已变化，请重开会话")
        inherited = session_tools.inherit(env or os.environ, agent, bypass_url)
        if agent == "codex":
            command = protected_codex(command, inherited)
        os.execvpe(binary, command, inherited)
        return
    # Nested tools above keep their parent's live gate even after switching off.
    if not protect:
        if env is not None:
            return os.execvpe(binary, command, env)
        return os.execv(binary, command)
    if not strict:
        if env is not None:
            os.execvpe(binary, command, env)
        if agent != "claude" or not cfg["chain"] or args in (["-v"], ["--version"], ["--help"], ["-h"]):
            os.execv(binary, command)

    def verify():
        if cfg != policy():
            raise ValueError("联动已变更，请重新启动会话")
        return verified_state(cfg["chain"], cfg["backend"])

    try:
        state = verify()
    except ValueError as exc:
        record_action(f"已拒绝启动 {agent} · {exc}")
        raise
    if strict:
        import clearpath_gate
        callbacks = []
        router = cfg["backend"] == "nikki"
        if cfg["backend"] == "clash":
            import controllers
            router = controllers.load(cfg["profile"])
            if router.get("profile") != cfg["profile"]:
                raise ValueError("Clash 配置已变化")
            state = verify()
        with clearpath_gate.session(command, env or os.environ, verify, bypass_url,
                                    router=router, proxy_ports=state["proxy_ports"],
                                    on_ready=callbacks.append) as guarded:
            if agent == "codex":
                wrapped, settings = guarded
                prefix = wrapped[:-len(command)]
                guarded = ([*prefix, *protected_codex(command, settings, prefix)], settings)
            supervise(*guarded, disconnect=callbacks[0], trusted=cfg)
        return
    supervise(command)


def supervise(command, env=None, *, disconnect=None, trusted=None):
    child = subprocess.Popen(command, env=env)

    def shutdown(signum, _frame):
        if child.poll() is None:
            child.send_signal(signum)
            child.send_signal(signal.SIGCONT)

    signal.signal(signal.SIGINT, lambda *_: None)
    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGHUP, shutdown)
    try:
        watch(child.pid, child=child, disconnect=disconnect, trusted=trusted)
        code = child.wait()
    except BaseException:
        shutdown(signal.SIGTERM, None)
        raise
    sys.exit(code if code >= 0 else 128 - code)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=("controllers", "show", "probe", "trust", "disable", "protect-new", "watch",
                                      "watch-adopted", "tick", "status"))
    p.add_argument("--client", choices=mihomo_guard.CLIENTS, default="lumaroute")
    p.add_argument("--credentials-stdin", action="store_true")
    p.add_argument("value", nargs="?")
    p.add_argument("birth", nargs="?")
    a = p.parse_args()
    if a.action in ("watch", "watch-adopted"):
        if not a.value or (a.action == "watch-adopted" and not a.birth):
            p.error("missing session identity")
        watch(int(a.value), a.birth if a.action == "watch-adopted" else None)
        return
    if a.action == "protect-new":
        if a.value not in ("on", "off"):
            p.error("expected on or off")
        result = protect_new(a.value == "on")
    elif a.action == "controllers":
        import controllers
        payload = json.load(sys.stdin)
        try:
            current = policy()
        except (ValueError, OSError):
            # Allow recovery when the active controller is offline. Retain its
            # identity to prevent accidental deletion of an active profile.
            current = json.loads(POLICY.read_text())
        result = controllers.handle(payload, current, save)
    elif a.client == "clash" and a.action in ("probe", "trust"):
        import clash
        import route
        import uuid
        fields = clash.credentials(json.load(sys.stdin) if a.credentials_stdin else None)
        expected = validate(json.loads(a.value or "null"), "clash") if a.action == "trust" else ()
        state = clash.snapshot(expected, fields, probe=True)
        if state.get("error"):
            raise ValueError(state["error"])
        chain = validate(state["chain"], "clash")
        result = {"chain": chain, "backend": "clash", "proxy_port": state["proxy_port"]}
        if a.action == "trust":
            profile = uuid.uuid4().hex
            fields.update(proxy_port=str(state["proxy_port"]), group=chain[0], profile=profile)
            route.write_json(clash.FILE, fields)
            save(chain, "clash", profile=profile)
    elif a.client == "nikki" and a.action in ("probe", "trust"):
        import nikki
        import route
        fields = nikki.credentials(json.load(sys.stdin) if a.credentials_stdin else None)
        expected = validate(json.loads(a.value or "null")) if a.action == "trust" else ()
        result = nikki.snapshot(expected, fields, probe=True)
        if result.get("error"):
            raise ValueError(result["error"])
        result = {"chain": validate(result["chain"]), "backend": "nikki"}
        if a.action == "trust":
            if a.credentials_stdin:
                route.write_json(nikki.FILE, fields)
            save(expected, "nikki")
    elif a.action in ("tick", "status"):
        result = status(track=a.action == "tick")
    elif a.action == "probe":
        result = {"chain": check(backend=a.client), "backend": a.client}
    else:
        if a.action == "trust":
            confirmed = validate(json.loads(a.value or "null"))
            check(confirmed, a.client)
            save(confirmed, a.client)
        elif a.action == "disable":
            save([])
        result = policy()
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except (KeyError, TypeError, OSError, ValueError, sqlite3.Error) as exc:
        print(json.dumps({"error": str(exc)}, ensure_ascii=False))
        sys.exit(2)
