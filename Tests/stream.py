"""Exercise the embedded terminal on an isolated Rex Server."""
import json
import os
import select
import signal
import subprocess
import sys
import time

rex, bridge = sys.argv[1:]
socket = os.environ["REX_TEST_SOCKET"]
assert socket.startswith("/tmp/rexp.") and socket.endswith("/test.sock")
cli = [rex, "--autostart=false", "-S", socket]
session = json.loads(subprocess.check_output(cli + [
    "new", "Stream", "--json", "--", "/bin/sh", "-c",
    "echo 'ready'; exec /bin/cat",
]))
sid = session["session_id"]
bid = session["initial_windows"][0]["block_ids"][0]
local = os.path.join(os.path.dirname(socket), "relay.sock")


def wait_for(term, token):
    data = bytearray()
    end = time.monotonic() + 5
    while token not in data:
        assert select.select([term.stdout], [], [], max(0, end - time.monotonic()))[0], "timeout"
        chunk = os.read(term.stdout.fileno(), 65536)
        assert chunk, "unexpected disconnect"
        data.extend(chunk)
    return bytes(data)


def dimensions():
    state = json.loads(subprocess.check_output(cli + [
        "block", "call", "-s", sid, "-b", bid, "size"
    ]))
    return state["columns"], state["rows"], state.get("owner")


def interact(path, reconnect, previous=None):
    with subprocess.Popen([bridge, path, sid, bid, "100", "30"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as term:
        try:
            assert select.select([term.stdout], [], [], 5)[0], "no snapshot"
            size = int.from_bytes(term.stdout.read(4), "big")
            assert 0 < size <= 64 * 1024 * 1024
            frame = term.stdout.read(size)
            assert len(frame) == size
            if reconnect:
                assert "测试".encode() in frame
            else:
                assert b"\x1b[2;1H" in frame
                assert b"ready" in frame and frame.count(b"\r\n") == 29, repr(frame[:180])
            cols, rows, owner = dimensions()
            assert (cols, rows) == (100, 30) and owner and owner != previous
            if not reconnect:
                for packet in [{"cols": 90, "rows": 28}, {"input": "测试\r"}]:
                    term.stdin.write(json.dumps(packet).encode() + b"\n")
                term.stdin.flush()
                wait_for(term, "测试\r\n测试".encode())
                vt = json.loads(subprocess.check_output(cli + [
                    "block", "call", "-s", sid, "-b", bid, "format", '{"format":"vt"}'
                ]))["content"]
                assert len(vt.split("\n")) == 28
        finally:
            term.terminate()


try:
    # A second app already owns a larger grid. A smaller reader must resize
    # before requesting its VT frame or the trailing rows hide the prompt.
    with subprocess.Popen([bridge, socket, sid, bid, "184", "63"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as desktop:
        try:
            wait_for(desktop, b"ready")
            cols, rows, previous = dimensions()
            assert (cols, rows) == (184, 63) and previous
            interact(socket, False, previous)
        finally:
            desktop.terminate()
    print("PASS switching live clients from 184x63 to 100x30")
    with subprocess.Popen(cli + ["forward", "new", "-s", sid, "-L", local + ":" + socket]) as relay:
        try:
            for _ in range(100):
                if os.path.exists(local):
                    break
                time.sleep(0.05)
            interact(local, True)
        finally:
            relay.send_signal(signal.SIGINT)
    print("PASS terminal VT, Unicode, Enter, resize, forward and reconnect")
finally:
    subprocess.run(cli + ["kill", sid], check=True)
