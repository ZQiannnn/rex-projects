"""Smoke test the app's login zsh using an empty home and a real pseudo-terminal."""
from pathlib import Path
import os
import pty
import select
import signal
import time
import sys
import tempfile

resources = Path(sys.argv[1]).resolve() / "Contents/Resources"
assert (resources / "Shell/.zshenv").is_file()
with tempfile.TemporaryDirectory(prefix="Blank Rex ") as folder:
    home = Path(folder)
    env = {"HOME":folder, "PATH":"/usr/bin:/bin:/usr/sbin:/sbin", "TERM":"dumb", "PS1":"rex-test-ready> ",
           "ZDOTDIR":str(resources / "Shell"), "LANG":"en_US.UTF-8"}

    def run(lines):
        pid, master = pty.fork()
        if pid == 0:
            os.chdir(folder)
            os.execve("/bin/zsh",["/bin/zsh","-il"],env)
        data = bytearray()
        deadline = time.monotonic() + 8
        sent = False
        try:
            while time.monotonic() < deadline:
                if select.select([master],[],[],0.2)[0]:
                    chunk = os.read(master,4096)
                    if not chunk:
                        break
                    data.extend(chunk)
                    if not sent and (b"rex-test-ready>" in data or b"\x1b[?2004h" in data):
                        os.write(master, (lines.strip()+"\nexit\n").encode())
                        sent = True
            else:
                os.kill(pid,signal.SIGKILL)
        finally:
            os.close(master)
            _, status = os.waitpid(pid,0)
        assert status == 0 and sent, data[-500:]

    run('''
for cmd in cc cl cr cx xr xl pi claude-auto codex-auto; do whence -w "$cmd" || exit 3; done > "$HOME/types"
print -r -- "$_rex_projects_route" > "$HOME/path"
''')
    route = resources / "Route"
    assert Path((home/"path").read_text().strip()) == route
    for tool in ("claude-auto","codex-auto","pi-auto"):
        assert os.access(route/tool, os.X_OK)
        # Intercept only the final executable so no login, network or tokens are needed.
        script = home/tool
        script.write_text('#!/bin/zsh -f\nprint -r -- "$0:t $*" >> "$HOME/log"\n')
        script.chmod(0o700)
    assert (home/"types").read_text().count(": function") == 9, (home/"types").read_text()
    run('''
_rex_projects_route="$HOME"
cc probe
cl probe
cr probe
cx probe
xr probe
xl probe
pi probe
codex-auto probe
claude-auto probe
''')
    assert (home/"log").read_text().splitlines() == [
        "claude-auto probe", "claude-auto --continue probe", "claude-auto --resume probe",
        "codex-auto probe", "codex-auto resume probe", "codex-auto resume --last probe",
        "pi-auto probe", "codex-auto probe", "claude-auto probe"]
    (home/".zshrc").write_text("alias cc='print custom-cc'\nalias cl='print custom-cl'\nfunction cx { print custom-cx }\n")
    run('cc > "$HOME/cc"\ncl > "$HOME/cl"\ncx > "$HOME/cx"')
    assert (home/"cc").read_text().strip() == "custom-cc"
    assert (home/"cl").read_text().strip() == "custom-cl"
    assert (home/"cx").read_text().strip() == "custom-cx"
    print("PASS blank login zsh, all seven shortcuts, auto launchers, resume arguments and custom overrides")


    # Exercise the real launcher in a PTY with isolated preferences and fake backends.
    import plistlib
    pref = home / "preferences.plist"
    launcher = home / "codex-auto"
    launcher.write_text((route/"codex-auto").read_text().replace("local.zqian.rex-projects", '"$HOME/preferences"'))
    (home/"sub-fallback.zsh").write_text("""
_sub_out() { [[ -f "$HOME/use-api" ]] }
_ai_native() { shift; print -r -- "native:$*" >> "$HOME/policy" }
_chat_codex() { print -r -- "api:$*" >> "$HOME/policy" }
""")
    run('"$HOME/codex-auto"')
    pref.write_bytes(plistlib.dumps({"codexSkipApprovals":True}))
    run('''
"$HOME/codex-auto"
"$HOME/codex-auto" resume
"$HOME/codex-auto" resume --last
touch "$HOME/use-api"
"$HOME/codex-auto" resume 01900000-1234-7555-8888-000000000001
"$HOME/codex-auto" -a on-request
"$HOME/codex-auto" exec check
"$HOME/codex-auto" </dev/null
''')
    pref.write_bytes(plistlib.dumps({"codexSkipApprovals":False}))
    run('"$HOME/codex-auto" resume')
    links = "-c features.tui_workspace=false"
    assert (home/"policy").read_text().splitlines() == [
        f"native:{links}", f"native:--ask-for-approval never {links}", f"native:--ask-for-approval never {links} resume",
        f"native:--ask-for-approval never {links} resume --last",
        f"api:--ask-for-approval never {links} resume 01900000-1234-7555-8888-000000000001",
        "api:-a on-request", "api:exec check", "api:", f"api:{links} resume"], (home/"policy").read_text()
    print("PASS Codex approval preference, native/API, resume, explicit policy and noninteractive calls")
