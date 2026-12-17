import json
import os
import sqlite3
from pathlib import Path
import subprocess
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

import egress
import mihomo_guard as guard


class GuardTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for change in (patch.object(egress, "ROOT", self.root),
                       patch.object(egress, "POLICY", self.root / "policy"),
                       patch.object(guard, "online", return_value=True)):
            change.start()
            self.addCleanup(change.stop)
        self.chain = [guard.GROUP, "Home", "Trusted"]
        self.api = {
            "configs": {"tun": {"enable": True}, "mode": "rule"},
            "proxies": {"proxies": {
                guard.GROUP: {"type": "Selector", "now": "Home", "all": ["Home", "Trusted"]},
                "Home": {"type": "Selector", "now": "Trusted", "all": ["Trusted", "Other"]},
                "Trusted": {"type": "AnyTLS"}, "Other": {"type": "AnyTLS"}}},
            "rules": {"rules": [{"type": "RuleSet", "payload": guard.RULE_SET,
                                  "proxy": guard.GROUP, "size": -1}]},
            "providers/rules": {"providers": {guard.RULE_SET: {"ruleCount": 227}}},
            "connections": {"connections": None},
        }

    def inspect(self):
        state = {"active": 0}
        guard.inspect(self.api.__getitem__, state, self.chain)
        return state

    def test_idle_and_actual_traffic(self):
        self.assertEqual(self.inspect()["chain"], self.chain)
        flow = {"metadata": {"host": "API.ANTHROPIC.COM."}, "chains": self.chain[::-1]}
        self.api["connections"]["connections"] = [flow, {"metadata": {"host": "other.test"}}]
        self.assertEqual(self.inspect()["active"], 1)
        flow["chains"] = ["Other", "Home", guard.GROUP]
        with self.assertRaises(ValueError):
            self.inspect()

    def test_group_drift_even_if_same_final_node(self):
        self.api["proxies"]["proxies"][guard.GROUP]["now"] = "Trusted"
        with self.assertRaises(ValueError):
            self.inspect()

    def test_refuse_ambiguous_or_direct(self):
        group = self.api["proxies"]["proxies"]
        for kind in ("Direct", "Reject", "LoadBalance", "Pass", "Compatible"):
            with patch.dict(group["Trusted"], type=kind), self.assertRaises(ValueError):
                self.inspect()
        with patch.dict(group["Home"], now="Home", all=["Home"]), self.assertRaises(ValueError):
            self.inspect()

    def test_network_tun_mode_rule_and_provider(self):
        for ctx in (patch.object(guard, "online", return_value=False),
                    patch.dict(self.api["configs"], mode="global"),
                    patch.dict(self.api["configs"]["tun"], enable=False),
                    patch.dict(self.api["rules"]["rules"][0], proxy="DIRECT"),
                    patch.dict(self.api["rules"]["rules"][0], extra={"disabled": True}),
                    patch.dict(self.api["providers/rules"]["providers"][guard.RULE_SET], ruleCount=0)):
            with ctx, self.assertRaises(ValueError):
                self.inspect()
        self.api["rules"]["rules"].insert(0, {"type": "DomainSuffix", "payload": "anthropic.com", "proxy": "DIRECT"})
        with self.assertRaises(ValueError):
            self.inspect()

    def test_local_auth_only(self):
        path = self.root / "lumaroute.sqlite"
        db = sqlite3.connect(path)
        self.addCleanup(db.close)
        db.executescript("create table app_state(id integer,payload text);"
                         "create table secrets(name text,value text);"
                         "insert into secrets values('controller-secret','fake')")
        for port in [1234, 0, 90000, "example.com:9090"]:
            with db:
                db.execute("delete from app_state")
                db.execute("insert into app_state values(1,?)",
                           (json.dumps({"settings":{"controllerPort":port}}),))
            if port == 1234:
                self.assertEqual(guard.controller(path), (1234, "fake"))
            else:
                with self.assertRaises(ValueError):
                    guard.controller(path)
        with db:
            db.execute("delete from secrets")
        self.assertIn("error", guard.snapshot(path=path))

    def test_recheck_on_confirmation(self):
        with patch.object(guard, "snapshot", return_value={"error": "changed"}), \
                patch("sys.argv", ["egress", "trust", json.dumps(self.chain)]), self.assertRaises(ValueError):
            egress.main()
        self.assertFalse(egress.POLICY.exists())

    def test_unlinked_status_skips_controller(self):
        with patch.object(egress, "snapshot") as inspect:
            for configured in (False, True):
                if configured:
                    egress.save([])
                state = egress.status(track=True)
                self.assertFalse(state["linked"])
                self.assertEqual(state["client"], {})
            inspect.assert_not_called()

    def test_running_guard_requires_explicit_disable(self):
        with self.assertRaisesRegex(ValueError, "联动配置丢失"):
            egress.policy(required=True)
        egress.save([])
        self.assertEqual(egress.policy(required=True), {"chain": []})

    def test_switch_only_changes_fresh_launches(self):
        import session_tools
        egress.save(self.chain, "clearpath")
        trusted = egress.policy(required=True)
        self.assertTrue(egress.policy(include_switch=True)["protectNew"])
        with patch.object(egress, "snapshot") as inspect, patch.dict(os.environ, {}, clear=True):
            egress.protect_new(False)
            self.assertEqual(egress.policy(required=True), trusted)
            self.assertEqual(egress.policy(), trusted)
            with patch("subprocess.check_output", return_value=b""), patch("controllers.profiles", return_value={}):
                self.assertFalse(egress.status()["protectNew"])
            with patch("os.execv") as native, patch("os.execvpe") as custom:
                egress.launch("claude", [])
                native.assert_called_once_with("claude", ["claude"])
                for agent in ("codex", "pi"):
                    egress.launch(agent, ["test"], agent=agent, env={"X":"1"})
                    custom.assert_called_with(agent, [agent, "test"], {"X":"1"})
                with patch.dict(os.environ, {session_tools.PARENT:"parent"}), \
                     patch.object(session_tools, "inherit", return_value={"HTTPS_PROXY":"inherited"}):
                    egress.launch("claude", [])
                    custom.assert_called_with("claude", ["claude"], {"HTTPS_PROXY":"inherited"})
            inspect.assert_not_called()

    def test_switch_revalidates_before_enabling(self):
        with self.assertRaises(ValueError):
            egress.protect_new(True)
        egress.save(self.chain, "nikki")
        egress.protect_new(False)
        saved = egress.POLICY.read_bytes()
        for bad in ({"error":"offline"}, {"chain":[guard.GROUP, "Other"]}):
            with patch.object(egress, "snapshot", return_value=bad), self.assertRaises(ValueError):
                egress.protect_new(True)
            self.assertEqual(egress.POLICY.read_bytes(), saved)
        with patch.object(egress, "snapshot", return_value={"chain":self.chain}):
            egress.protect_new(True)
        self.assertTrue(egress.policy(include_switch=True)["protectNew"])
        self.assertEqual(egress.policy(), {"chain":self.chain, "backend":"nikki"})
        egress.save(self.chain, "nikki", protectNew=0)
        with self.assertRaises(ValueError):
            egress.policy(include_switch=True)

    def test_linked_offline_blocks_launch(self):
        egress.save(self.chain)
        with patch.object(guard, "snapshot", return_value={"error": "offline"}), \
                patch("subprocess.Popen") as start, self.assertRaises(ValueError):
            egress.launch("/bin/false", [])
        start.assert_not_called()

    def test_pause_and_recover_real_child(self):
        egress.save(self.chain)
        child = subprocess.Popen(["/bin/sleep", "20"])
        state = {"chain": self.chain}
        def wait_for(stopped):
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                self.assertIsNone(child.poll())
                stat = subprocess.check_output(["ps", "-p", str(child.pid), "-o", "state="]).strip()
                if stat.startswith(b"T") == stopped:
                    return
                time.sleep(.03)
            self.fail("child did not enter expected state")
        with patch.object(guard, "snapshot", side_effect=lambda *_: dict(state)), patch.object(egress, "POLL", .07):
            thread = threading.Thread(target=egress.watch, args=(child.pid,), kwargs={"child": child})
            thread.start()
            try:
                for failure in ("node changed", "offline", "disabled"):
                    state["error"] = failure
                    wait_for(True)
                    if failure == "disabled":
                        egress.save([])
                    else:
                        del state["error"]
                    wait_for(False)
                thread.join(2)
                self.assertFalse(thread.is_alive())
            finally:
                child.kill()
                child.wait()
                thread.join(2)


if __name__ == "__main__":
    unittest.main()
