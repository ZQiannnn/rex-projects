"""Exercise the embedded terminal on an isolated Rex Server."""
import json
import os
import select
import signal
import socket as net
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


def check_keepalive():
    # Relay the two real Rex handshakes, then send control WebSocket Pings
    # immediately instead of waiting five minutes for the server timeout.
    path = os.path.join(os.path.dirname(socket), "ping.sock")
    peers = {}
    with net.socket(net.AF_UNIX) as listener:
        listener.bind(path)
        listener.listen()
        with subprocess.Popen([bridge, path, sid, bid, "100", "30"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as term:
            try:
                deadline = time.monotonic() + 5
                while True:
                    ready = select.select([listener, term.stdout, *peers], [], [],
                                          max(0, deadline - time.monotonic()))[0]
                    assert ready, "no terminal frame"
                    if term.stdout in ready:
                        size = int.from_bytes(term.stdout.read(4), "big")
                        assert size and len(term.stdout.read(size)) == size
                        break
                    for src in ready:
                        if src is listener:
                            client, _ = listener.accept()
                            server = net.socket(net.AF_UNIX)
                            server.connect(socket)
                            peers[client], peers[server] = server, client
                        else:
                            data = src.recv(65536)
                            assert data, "stream closed before snapshot"
                            peers[src].sendall(data)
                # The first connection is control. No terminal input should
                # be needed for the client to send a masked, empty Pong.
                control = next(iter(peers))
                control.settimeout(2)
                for fragment in (b"", b'{"input":"unfinished'):
                    term.stdin.write(fragment)
                    term.stdin.flush()
                    control.sendall(b"\x89\x00")
                    pong = control.recv(6, net.MSG_WAITALL)
                    assert len(pong) == 6 and pong[:2] == b"\x8a\x80", "missing control pong"
                print("PASS control keepalive with idle keyboard and partial input")
            finally:
                term.terminate()
                for peer in peers:
                    peer.close()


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
    check_keepalive()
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


# Dense, full-size alternate screens produce a binary Ghostty snapshot larger
# than one Rex data message (64 KiB). None of its cell records are PTY text.
grid_file = os.path.join(os.path.dirname(socket), "grid")
with open(grid_file, "w", encoding="utf-8") as f:
    f.write("\x1b[?1049h\x1b[2J")
    for row in range(1, 51):
        f.write(f"\x1b[{row};1H\x1b[48;2;50;50;50m第{row}行" + "─" * 188 + "\x1b[0m")
    f.write("\x1b[10;45r\x1b[45;1H")
grid = json.loads(subprocess.check_output(cli + [
    "new", "LargeScreen", "--json", "--shell=none", "--", "/bin/sh", "-c",
    'stty -echo; read first; cat "$1"; read second; printf "READY-中文"; read last',
    "grid", grid_file,
]))
sid = grid["session_id"]
bid = grid["initial_windows"][0]["block_ids"][0]
try:
    ref = ["-s", sid, "-b", bid]
    subprocess.check_output(cli + ["block", "call", *ref, "resize", '{"columns":203,"rows":50}'])
    subprocess.check_call(cli + ["block", "send", *ref, "draw\r"])
    for _ in range(60):
        if "第50行" in subprocess.check_output(cli + ["capture", *ref, "--trim"]).decode():
            break
        time.sleep(.05)
    else:
        raise AssertionError("grid not drawn")
    with subprocess.Popen([bridge, socket, sid, bid, "203", "50"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as term:
        try:
            size = int.from_bytes(term.stdout.read(4), "big")
            assert 0 < size < 64 * 1024 * 1024
            frame = term.stdout.read(size).decode()
            assert frame.count("─") == 50 * 188 and "\x1b[10;45r" in frame
            term.stdin.write(json.dumps({"input": "next\r"}).encode() + b"\n")
            term.stdin.flush()
            marker = "READY-中文".encode()
            live = wait_for(term, marker)
            # Rex may include an in-band resize announcement after the snapshot.
            assert b"\x00" not in live and "�" not in live.decode()
            assert live.count(marker) == 1
            print("PASS fragmented 203x50 snapshot, scroll region and live Unicode")
        finally:
            term.terminate()
finally:
    subprocess.run(cli + ["kill", sid], check=True)


# Probe the PTY after attachment, as a running TUI would on focus. The server
# must answer even when the local renderer is still replaying the initial VT.
probe = r"""
import os, select, tty
tty.setraw(0)
os.write(1, b"PROBE-READY")
os.read(0, 1)
os.write(1, b"\x1b]10;?\x07\x1b]11;?\x1b\\\x1b[?996n")
reply = b""
while select.select([0], [], [], .3)[0]:
    reply += os.read(0, 1024)
os.write(1, b"REPLY-" + reply.hex().encode() + b"-END")
os.read(0, 1)
"""
color = json.loads(subprocess.check_output(cli + [
    "new", "Colors", "--json", "--shell=none", "--", sys.executable, "-B", "-c", probe,
]))
sid = color["session_id"]
bid = color["initial_windows"][0]["block_ids"][0]
try:
    with subprocess.Popen([bridge, socket, sid, bid, "100", "30"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0) as term:
        try:
            wait_for(term, b"PROBE-READY")
            term.stdin.write(b'{"input":"?"}\n')
            data = wait_for(term, b"-END")
            reply = bytes.fromhex(data.split(b"REPLY-")[1].split(b"-END")[0].decode())
            assert reply == (b"\x1b]10;rgb:f3f3/f5f5/fafa\x07"
                             b"\x1b]11;rgb:1111/1414/1818\x1b\\\x1b[?997;1n"), reply
            assert b"\x1b]10;?" not in data and b"\x1b]11;?" not in data and b"\x1b[?996n" not in data
            print("PASS dark terminal colors and single PTY response")
        finally:
            term.terminate()
finally:
    subprocess.run(cli + ["kill", sid], check=True)
