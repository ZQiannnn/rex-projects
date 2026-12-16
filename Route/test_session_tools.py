import os
import socket
import socketserver
import subprocess
import sys
import unittest
from unittest.mock import patch

import clearpath_gate as gate
import session_tools as tools
import egress
from test_clearpath import running


class SessionToolsTests(unittest.TestCase):
    def test_codex_compatibility_and_argument_order(self):
        prefix = ["sandbox-exec", "-p", "profile"]
        env = {"PATH": "/usr/bin"}
        for tail in ([], ["resume", "--last"], ["fork", "id"], ["--", "--no-daemon"]):
            command = ["codex", "-c", "model_provider=private", *tail]
            with patch("subprocess.run", return_value=subprocess.CompletedProcess(
                    [], 0, b"  --no-daemon  Run without shared server")) as probe:
                result = egress.protected_codex(command, env, prefix)
                self.assertEqual(result, ["codex", "--no-daemon", *command[1:]])
                self.assertEqual(probe.call_args.args[0], [*prefix, "codex", "--help"])
                self.assertIs(probe.call_args.kwargs["env"], env)
        with patch("subprocess.run") as probe:
            command = ["codex", "resume", "--no-daemon", "--last"]
            self.assertEqual(egress.protected_codex(command, env), command)
            probe.assert_not_called()

    def test_codex_older_version_and_failed_probe(self):
        cmd = ["codex", "exec", "test"]
        for value in (subprocess.CompletedProcess([], 0, b"help"),
                      subprocess.CompletedProcess([], 1, b"--no-daemon"),
                      subprocess.TimeoutExpired(cmd, 5), OSError()):
            with patch("subprocess.run", side_effect=[value]):
                self.assertEqual(egress.protected_codex(cmd, {}), cmd)

    def test_guarded_codex_only(self):
        for backend in ("nikki", "clearpath"):
            cfg = {"chain": ["AI", "Home"], "backend": backend}
            for agent in ("codex", "claude"):
                with patch.object(egress, "policy", return_value=cfg), patch.object(egress, "check"), \
                     patch.object(egress, "supervise") as start, patch.object(gate, "session") as session, \
                     patch.object(egress, "protected_codex", return_value=[agent, "--no-daemon"]) as compat:
                    def guarded(command, env, verify, bypass, *, router, on_ready):
                        self.assertEqual(router, backend == "nikki")
                        on_ready(lambda: None)
                        from contextlib import nullcontext
                        return nullcontext((["sandbox", *command], env))
                    session.side_effect = guarded
                    with patch.dict(os.environ, {}, clear=True):
                        egress.launch(agent, [], agent=agent)
                    self.assertEqual(compat.called, agent == "codex")
                    expected = ["sandbox", agent] + (["--no-daemon"] if agent == "codex" else [])
                    self.assertEqual(start.call_args.args[0], expected)

    def test_nested_codex_reuses_verified_environment(self):
        cfg = {"chain": ["AI", "Home"], "backend": "nikki"}
        with patch.dict(os.environ, {tools.PARENT: "session"}), patch.object(egress, "policy", return_value=cfg), \
             patch.object(tools, "inherit", return_value={"x": "y"}), patch("os.execvpe") as execute, \
             patch("subprocess.run", return_value=subprocess.CompletedProcess([], 0, b"--no-daemon")) as probe:
            egress.launch("codex", ["resume", "--last"], agent="codex")
            self.assertEqual(probe.call_args.args[0], ["codex", "--help"])
            execute.assert_called_once_with("codex", ["codex", "--no-daemon", "resume", "--last"], {"x": "y"})

    def test_ssh_options_only_apply_to_development_children(self):
        env = {"PATH":"/usr/bin"}
        child = tools.environment(env,55555)
        self.assertNotIn('GIT_SSH_COMMAND',env)
        self.assertIn('127.0.0.1:55555',child['GIT_SSH_COMMAND'])
        self.assertEqual(tools.environment(dict(env,GIT_SSH_COMMAND='custom'),55555)['GIT_SSH_COMMAND'],'custom')
        self.assertNotIn('GIT_SSH_COMMAND',tools.environment(dict(env,AI_ROUTE_LOOPBACK='0'),55555))

    def test_no_inherited_launch_without_a_real_sandbox(self):
        fake = f'{os.getpid()}:12345:' + 'd'*64
        with patch.dict(os.environ,{tools.PARENT:fake}),patch.object(tools,'in_sandbox',return_value=False), \
                patch.object(egress,'policy',return_value={'chain':['AI','Home'],'backend':'clearpath'}), \
                patch('os.execvpe') as execute,self.assertRaises(ValueError):
            egress.launch('/bin/false',[])
        execute.assert_not_called()

    def test_only_known_databases(self):
        with patch.object(subprocess,'check_output',side_effect=[
                b'/opt/bin/postgres',b'/opt/bin/other', b'/usr/bin/socat',
                b'socat TCP-LISTEN:15432,reuseaddr,fork TCP:example.test:5432']):
            ports=tools.database_ports({5432:{1},6379:{2},15432:{3},7890:{1},3306:{1,3}})
        self.assertEqual(ports,{5432,15432})
        with patch.object(subprocess,'check_output',side_effect=[b'socat',b'socat TCP-LISTEN:15432 TCP:other:7890']):
            self.assertFalse(tools.database_ports({15432:{9}}))

    @unittest.skipUnless(sys.platform=='darwin','macOS sandbox')
    def test_nested_session_requires_parent_live_policy_and_real_mac_sandbox(self):
        probe = """
import os,session_tools as tools
try:
    e=tools.inherit(os.environ,'codex',None)
    assert e['HTTPS_PROXY']==os.environ['HTTPS_PROXY']
    print('ok')
except (OSError, ValueError):
    print('denied')
"""
        stopped=False
        def verify():
            if stopped:
                raise ValueError('offline')
        for router in (True,False):
            stopped=False
            with gate.session([sys.executable,'-c',probe],os.environ,verify,router=router) as (cmd,env):
                def check(options):
                    result=subprocess.run(cmd,env=options,capture_output=True,text=True,timeout=10)
                    self.assertEqual(result.returncode,0,result.stderr)
                    return result.stdout.strip()
                self.assertEqual(check(env),'ok')
                tamper=env.copy()
                tamper[tools.PARENT]=tamper[tools.PARENT][:-64]+'0'*64
                self.assertEqual(check(tamper),'denied')
                with patch.object(tools,'is_ancestor',return_value=False):
                    self.assertEqual(check(env),'denied')
                stopped=True
                self.assertEqual(check(env),'denied')
            self.assertEqual(check(env),'denied')

    def test_ssh_10_handshake_and_closing_active_bridges(self):
        opened=[]
        class Proxy(socketserver.StreamRequestHandler):
            def handle(self):
                self.request.settimeout(3)
                opened.append(self.rfile.readline())
                while self.rfile.readline().strip():
                    pass
                self.wfile.write(b'HTTP/1.1 200 OK\r\n\r\n')
                self.rfile.read(1)
        callbacks=[]
        with running(socketserver.ThreadingTCPServer(('127.0.0.1',0),Proxy)) as address, \
                patch.object(gate.mihomo_guard,'CLEARPATH_PORT',address[1]), \
                gate.session([],{},lambda:None,on_ready=callbacks.append) as (_,env):
            with socket.create_connection(('127.0.0.1',int(env['AI_ROUTE_SSH_PORT'])),timeout=3) as c:
                c.sendall(b'CONNECT git.example.test:22 HTTP/1.0\r\n\r\n')
                with c.makefile('rb') as reply:
                    self.assertTrue(reply.readline().startswith(b'HTTP/1.0 200 '))
                    self.assertEqual(reply.readline(),b'\r\n')
                    callbacks[0]()
                    self.assertEqual(reply.read(1),b'')
        self.assertEqual(len(opened),1)
        self.assertTrue(opened[0].startswith(b'CONNECT git.example.test:22 '))

    @unittest.skipUnless(sys.platform=='darwin','macOS shell')
    def test_dev_shell_preserves_ssh_verification_and_uses_proxy(self):
        for shell in ('/bin/zsh','/bin/bash'):
            with gate.session([shell,'-lc','ssh -G example.test'],os.environ,lambda:None) as (cmd,env):
                if 'BASH_ENV' in os.environ:continue
                result=subprocess.run(cmd,env=env,timeout=10,capture_output=True,text=True)
                self.assertEqual(result.returncode,0)
                expected='proxycommand /usr/bin/nc -X connect -x 127.0.0.1:'+env['AI_ROUTE_SSH_PORT']
                self.assertIn(expected,result.stdout)
