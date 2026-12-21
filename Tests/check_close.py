"""Exercise real foreground processes and the exact Lua close policy."""
import json
import os
from pathlib import Path
import subprocess
import time

sock = os.environ["REX_TEST_SOCKET"]
assert sock.startswith("/tmp/rexp.")
base = [os.environ["REX_TEST_BINARY"], "--autostart=false", "-S", sock]
source = Path("Sources/Rex.swift").read_text()


def lua_part(name):
    return source.split("static let " + name + " = ", 1)[1].split('#"""', 1)[1].split('"""#', 1)[0]


lua = lua_part("programIdentity") + lua_part("checkClose")


def call(*args):
    return json.loads(subprocess.check_output(base + list(args)))


def close(pane=None, confirmed=False, seen=None):
    args = ["do", "-e", lua, "--json", "sid="+sid, "wid="+wid]
    if pane:
        args.append("bid="+pane)
    if confirmed:
        args.append("confirmed=true")
    for key, value in (seen or {}).items():
        args.append(f"read_{key}={value}")
    return call(*args)


def start():
    s = call("new", "CloseQA", "--window", "Terminal", "--json", "--shell=none", "--", "/bin/zsh", "-f", "-i")
    window = s["initial_windows"][0]
    return s["session_id"], window["window_id"], window["block_ids"][0]


def cleanup():
    subprocess.run(base+["kill", sid],stderr=subprocess.DEVNULL)


# A foreground launcher alone cannot distinguish a busy agent from an idle one.
for app, expected, state in [("codex","Codex","idle"), ("claude","Claude","idle"), ("pi","Pi","idle"),
                             ("codex","Codex","working"), ("claude","Claude","blocked"), ("pi","Pi","error"),
                             ("codex","Codex","done"), ("claude","Claude","done"), ("pi","Pi","done")]:
    sid, wid, first = start()
    try:
        command = f"""/bin/zsh -fc 'printf "\\033]7501;state={state}:app={app}\\007"; sleep 20; :'\r"""
        subprocess.run(base+["block","send","-s",sid,"-b",first,command],check=True)
        for _ in range(50):
            status = call("block","call","-s",sid,"-b",first,"program_status")
            if status.get("records"):
                break
            time.sleep(.05)
        fg = call("block","call","-s",sid,"-b",first,"process")["foreground"]
        assert fg["name"] == "zsh" and status["records"][0]["owner"]["pid"] == fg["pid"], (fg,status)
        snapshot = call("do","-e",lua_part("programIdentity")+lua_part("query"),"--json")
        tab = next(t for s in snapshot["sessions"] for t in s["tabs"] if t["id"] == wid)
        assert tab["title"] == expected
        assert tab["state"] == state, tab
        if state != "idle":
            assert close().get("jobs") == [expected]
            assert close(first).get("jobs") == [expected]
            stamp = tab["reports"][first]["stamp"]
            seen = {first: expected + "|" + stamp}
            if state == "done":
                assert close(seen={first: expected + "|old"}).get("jobs") == [expected]
                assert close(seen={first: "Other|" + stamp}).get("jobs") == [expected]
                if app == "pi":
                    call("split","-s",sid,"-b",first,"--json","--shell=none","--","/bin/sleep","30")
                    time.sleep(.3)
                    assert close(seen=seen).get("jobs") == ["sleep"]
                    assert close(first,seen=seen).get("closed")
                    assert close().get("jobs") == ["sleep"]
                else:
                    assert close(seen=seen).get("closed")
            else:
                assert close(seen=seen).get("jobs") == [expected]
                assert close(confirmed=True).get("closed")
        elif app == "pi":
            # Closing a tab must still protect another pane's foreground command.
            other = call("split","-s",sid,"-b",first,"--json","--shell=none","--","/bin/sleep","30")
            time.sleep(.3)
            assert close().get("jobs") == ["sleep"]
            assert close(first).get("closed")
            assert close().get("jobs") == ["sleep"]
        else:
            assert close().get("closed")
    finally:
        cleanup()
print("PASS idle and read-done Codex, Claude and Pi close immediately, unread, stale and busy panes require confirmation")

sid, wid, first = start()
try:
    other = call("split", "-s", sid, "-b", first, "--json", "--shell=none", "--", "/bin/sleep", "30")
    busy = other["block_ids"][0]
    time.sleep(.3)
    assert close().get("jobs") == ["sleep"]
    assert close(busy).get("jobs") == ["sleep"]
    assert close(busy, True).get("closed")
    assert close().get("closed")
    print("PASS active commands require confirmation, idle zsh closes immediately")
finally:
    cleanup()
