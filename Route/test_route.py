import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shlex
import tempfile
import subprocess
import sys
import time
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("route", Path(__file__).with_name("route.py"))
route = importlib.util.module_from_spec(spec)
spec.loader.exec_module(route)


class RouteFixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for key, value in [("ROOT", self.root), ("CONFIG", self.root / "config.json"), ("CACHE", self.root / "cache")]:
            context = patch.object(route, key, value)
            context.start()
            self.addCleanup(context.stop)
        context = patch.dict(os.environ, {}, clear=True)
        context.start()
        self.addCleanup(context.stop)
        route.write_json(self.root / ".claude.json", {"oauthAccount": {"accountUuid": "account-a"}})

    def data(self, session="session-a", used=20):
        return {"session_id": session, "cost": {"total_api_duration_ms": 10},
                "rate_limits": {"five_hour": {"used_percentage": used, "resets_at": 5000},
                                "seven_day": {"used_percentage": 10, "resets_at": 50000}}}

class RouteTests(RouteFixture):
    def test_manual_override_does_not_need_quota_or_auth(self):
        for mode, expected in [("chat", 0), ("native", 1)]:
            route.write_json(route.CONFIG, {"claude": mode})
            with patch.object(route, "quota", side_effect=AssertionError("must not inspect quota")), patch.object(route.subprocess, "run", side_effect=AssertionError("must not inspect auth")), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(route.decide("claude"), expected)

    def test_low_threshold_and_expired_data(self):
        for remaining, fresh, expected in [(5, True, "chat"), (6, True, "native"), (0, False, "native")]:
            self.assertEqual(route.choose("auto", {"fresh": fresh, "windows": [{"remaining": remaining}]}, 5)[0], expected)

    def test_missing_data_uses_native(self):
        self.assertEqual(route.choose("auto", route.quota("claude", now=1000), 5)[0], "native")

    def test_codex_api_key_is_not_a_subscription_login(self):
        result = route.subprocess.CompletedProcess([], 0, "", "API key configured - <masked>\n")
        with patch.object(route, "native_binary", return_value="/usr/local/bin/codex"), patch.object(route.subprocess, "run", return_value=result):
            signed_in, reason = route.native_auth("codex")
        self.assertFalse(signed_in)
        self.assertIn("API Key", reason)

    def test_codex_chatgpt_login_is_recognized(self):
        result = route.subprocess.CompletedProcess([], 0, "", "Logged in using ChatGPT\n")
        with patch.object(route, "native_binary", return_value="/usr/local/bin/codex"), patch.object(route.subprocess, "run", return_value=result):
            self.assertTrue(route.native_auth("codex")[0])

    def test_signed_out_auto_selects_chat_even_with_old_healthy_quota(self):
        with patch.object(route, "native_auth", return_value=(False, "订阅未登录")):
            result = route.decision("codex", {"codex": "auto"}, {"fresh": True, "windows": [{"remaining": 100}]}, 5)
        self.assertEqual(result[0], "chat")

    def test_cache_expiry_and_reset(self):
        route.record_claude(self.data(), now=1000)
        self.assertTrue(route.quota("claude", now=1100)["fresh"])
        self.assertFalse(route.quota("claude", now=2000)["fresh"])
        self.assertEqual(route.quota("claude", now=60000)["windows"], [])

    def test_idle_redraw_does_not_refresh_timestamp(self):
        route.record_claude(self.data(), now=1000)
        route.record_claude(self.data(), now=1800)
        self.assertEqual(route.claude_snapshot()["updated_at"], 1000)

    def test_old_session_redraw_does_not_override_new_session(self):
        route.record_claude(self.data(), now=1000)
        route.record_claude(self.data("session-b", 50), now=1200)
        route.record_claude(self.data(), now=1500)
        self.assertEqual(route.claude_snapshot()["windows"][0]["remaining"], 50)

    def test_account_change_drops_old_cache(self):
        route.record_claude(self.data(), now=1000)
        route.write_json(self.root / ".claude.json", {"oauthAccount": {"accountUuid": "account-b"}})
        self.assertEqual(route.claude_snapshot(), {})

    def test_api_session_cannot_write_subscription_cache(self):
        with patch.dict(os.environ, {"AI_ROUTE_PROVIDER": "chat"}):
            route.record_claude(self.data(), now=1000)
        self.assertEqual(route.claude_snapshot(), {})

    def test_quota_cache_contains_only_numeric_snapshot_and_hashes(self):
        data = self.data()
        data["transcript_path"] = "/private/conversation.jsonl"
        data["api_key"] = "must-not-store"
        route.record_claude(data, now=1000)
        serialized = next((route.CACHE / "claude").glob("*.json")).read_text()
        self.assertNotIn("must-not-store", serialized)
        self.assertNotIn("conversation", serialized)
        self.assertNotIn("account-a", serialized)

    def test_codex_window_label_comes_from_actual_duration(self):
        path = self.root / ".codex/sessions/2026/11/30/session.jsonl"
        path.parent.mkdir(parents=True)
        record = {"type": "event_msg", "timestamp": "2026-11-30T07:00:00Z", "payload": {"type": "token_count", "rate_limits": {"limit_id": "codex", "primary": {"window_minutes": 10080, "used_percent": 81, "resets_at": 1796123905}}}}
        path.write_text(json.dumps(record) + "\n")
        data = route.codex_snapshot()
        self.assertEqual(data["windows"][0]["name"], "7d")
        self.assertEqual(data["windows"][0]["remaining"], 19)

    def test_codex_record_before_login_change_is_not_reused(self):
        self.test_codex_window_label_comes_from_actual_duration()
        route.write_json(self.root / ".codex/auth.json", {})
        os.utime(self.root / ".codex/auth.json", (1900000000, 1900000000))
        self.assertEqual(route.codex_snapshot(), {})

    def test_hud_with_usage_polling_enabled_is_not_started(self):
        entry = self.root / ".claude/plugins/cache/claude-hud/claude-hud/0.0.10/src/index.ts"
        entry.parent.mkdir(parents=True)
        entry.write_text("")
        bun = self.root / ".bun/bin/bun"
        bun.parent.mkdir(parents=True)
        bun.write_text("")
        route.write_json(self.root / ".claude/plugins/claude-hud/config.json", {"display": {"showUsage": True}})
        with patch.object(route.sys, "stdin", io.StringIO(json.dumps({"model": {"display_name": "Claude"}}))), patch.object(route.subprocess, "run", side_effect=AssertionError("must not run unsafe HUD")), contextlib.redirect_stdout(io.StringIO()):
            route.render_statusline()


class ClaudeStatusLineTests(RouteFixture):
    def setUp(self):
        super().setUp()
        route.CACHE = route.storage.cache(self.root)
        self.user = self.root / ".claude/settings.json"
        self.project = self.root / "Project with spaces"
        self.project.mkdir()
        cwd = patch.object(route.Path, "cwd", return_value=self.project)
        cwd.start()
        self.addCleanup(cwd.stop)
        self.payload = self.data(used=96)
        for rate in self.payload["rate_limits"].values():
            rate["resets_at"] += time.time()
        self.payload["model"] = {"display_name": "Sonnet"}

    def callback(self, *args):
        command = route.claude_session_args(list(args))
        self.assertEqual(command[0], "--settings")
        self.assertEqual(command[2:], list(args))
        return json.loads(command[1])["statusLine"]["command"]

    def invoke(self, callback, payload, **env):
        return subprocess.run(shlex.split(callback), input=payload, capture_output=True, cwd=self.project,
                              env=dict(HOME=str(self.root), PATH="/usr/bin:/bin", **env), timeout=10)

    def test_new_install_first_response_and_routing(self):
        callback = self.callback("--model", "fable")
        first = self.invoke(callback, b'{"model":{"display_name":"Sonnet"}}')
        self.assertEqual(first.stdout, b"Sonnet\n")
        self.assertFalse(route.quota("claude")["fresh"])
        result = self.invoke(callback, json.dumps(self.payload).encode())
        self.assertEqual(result.stdout.decode(), "Sonnet · 5h 4% left · 7d 90% left\n")
        self.assertEqual(route.choose("auto", route.quota("claude"), 5)[0], "chat")
        self.assertFalse(self.user.exists())

    def test_existing_statusline_preserves_input_output_and_exit_code(self):
        command = "printf 'custom-marker\\n'; /bin/cat; exit 3"
        route.write_json(self.user, {"statusLine": {"type": "command", "command": command, "padding": 1}})
        before = self.user.read_bytes()
        callback = self.callback("--resume", "session-id")
        self.assertNotIn("custom-marker", callback)
        raw = json.dumps(self.payload, indent=2).encode() + b"\n\n"
        result = self.invoke(callback, raw)
        self.assertEqual(result.returncode, 3)
        self.assertEqual(result.stdout, b"custom-marker\n" + raw)
        self.assertTrue(route.quota("claude")["fresh"])
        self.assertEqual(self.user.read_bytes(), before)
        route.write_json(self.user, {"statusLine": {"type": "command", "command": "echo changed"}})
        self.assertNotIn(b"changed", self.invoke(callback, raw).stdout)

    def test_explicit_settings_project_overrides_and_noninteractive_commands(self):
        for args in (["--settings", "{}"], ["--settings=x"], ["--setting-sources=user"],
                     ["--help"], ["--version"], ["auth", "status"], ["--print", "prompt"], ["-p"]):
            self.assertEqual(route.claude_session_args(args), args)
        for path in [self.project / ".claude/settings.local.json", self.project / ".claude/settings.json"]:
            route.write_json(path, {"statusLine": {"type": "command", "command": "exit 1"}})
            self.assertEqual(route.claude_session_args([]), [])
            path.unlink()
        self.user.parent.mkdir()
        self.user.write_text("{")
        self.assertEqual(route.claude_session_args([]), [])

    def test_provider_session_does_not_populate_cache(self):
        callback = self.callback()
        result = self.invoke(callback, json.dumps(self.payload).encode(), AI_ROUTE_PROVIDER="custom")
        self.assertEqual(result.stdout, b"Sonnet\n")
        self.assertFalse(route.quota("claude")["fresh"])

    def test_ordinary_settings_and_interactive_prompt(self):
        route.write_json(self.user, {"theme": "dark"})
        callback = self.callback("review this file")
        result = self.invoke(callback, json.dumps(self.payload).encode(), LANG="zh_CN.UTF-8")
        self.assertIn("5h 剩余 4%", result.stdout.decode())
        self.assertEqual(json.loads(self.user.read_text()), {"theme": "dark"})
        with patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": str(self.root / "alternate")}):
            self.assertEqual(route.claude_session_args([]), [])


class ProviderTests(RouteFixture):
    def make_provider(self, name="Gateway", **values):
        return route.save_provider(dict(name=name, claude_url="https://claude.example.test", codex_url="https://codex.example.test/v1", api_key="test-secret-only", **values))

    def test_init_ignores_legacy_keys_and_preserves_configured_providers(self):
        legacy = self.root / ".config/octopus.key"
        legacy.parent.mkdir(parents=True)
        legacy.write_text("obsolete")
        self.assertEqual(route.providers(), [])
        provider = self.make_provider()
        route.init_providers()
        self.assertEqual(route.key_path(provider["id"]).read_text(), "test-secret-only")
        self.assertEqual(len(route.providers()), 1)

    def test_independent_selections_survive_mode_change(self):
        first = self.make_provider("First")
        second = self.make_provider("Second")
        route.select_provider("claude", first["id"])
        route.select_provider("codex", second["id"])
        with patch.object(sys, "argv", ["ai-route", "set", "claude", "native"]), contextlib.redirect_stdout(io.StringIO()):
            route.main()
        self.assertEqual(route.settings()["selected_providers"], {"claude": first["id"], "codex": second["id"]})
        self.assertEqual(route.settings()["claude"], "native")

    def test_update_blank_key_preserves_secret_and_status_never_exposes_it(self):
        first = self.make_provider()
        updated = route.save_provider(dict(first, name="Renamed", api_key=""))
        self.assertEqual(updated["name"], "Renamed")
        self.assertTrue(updated["has_key"])
        self.assertEqual(route.key_path(first["id"]).read_text(), "test-secret-only")
        with patch.object(route, "native_auth", return_value=(True, "订阅已登录")):
            for result in (updated, route.provider_list(), route.summary()):
                self.assertNotIn("test-secret-only", json.dumps(result))
        self.assertNotIn("api_key", route.providers_path().read_text().replace('"claude_auth": "api_key"', ""))

    def test_delete_selected_is_rejected_unused_removes_key(self):
        first = self.make_provider()
        route.select_provider("claude", first["id"])
        with self.assertRaisesRegex(ValueError, "正在使用"):
            route.delete_provider(first["id"])
        second = self.make_provider("Other")
        route.select_provider("claude", second["id"])
        route.delete_provider(first["id"])
        self.assertFalse(route.key_path(first["id"]).exists())
        self.assertFalse(any(row["id"] == first["id"] for row in route.providers()))

    def test_invalid_address_or_id_never_changes_saved_key(self):
        first = self.make_provider()
        for url in ("file:///tmp/foo", "https://host/?api_key=bad", "https://user:pass@host", "https://host/#key", "https://host:bad", "https://bad host"):
            with self.assertRaises(ValueError):
                route.save_provider(dict(first, claude_url=url, api_key="replacement"))
        with self.assertRaises(ValueError):
            route.save_provider(dict(first, id="../escape", api_key="replacement"))
        self.assertEqual(route.key_path(first["id"]).read_text(), "test-secret-only")

    def test_only_supported_agents_selectable_and_active_endpoint_cannot_be_removed(self):
        row = route.save_provider(dict(name="Claude only", claude_url="https://test.example", api_key="fake"))
        with self.assertRaises(ValueError):
            route.select_provider("codex", row["id"])
        route.select_provider("claude", row["id"])
        with self.assertRaises(ValueError):
            route.save_provider(dict(row, claude_url="", codex_url="https://codex.example/v1"))

    def test_missing_key_fails_without_starting_client(self):
        row = self.make_provider()
        route.select_provider("claude", row["id"])
        route.key_path(row["id"]).unlink()
        with patch.object(route, "native_binary", side_effect=AssertionError("must not launch")), self.assertRaisesRegex(ValueError, "API Key"):
            route.api_launch("claude", [])

    def test_claude_launch_uses_selected_endpoint_and_auth_without_shell_interpolation(self):
        row = self.make_provider(claude_auth="bearer", bypass_proxy=True, claude_model="provider-default")
        route.select_provider("claude", row["id"])
        environment = {"ANTHROPIC_API_KEY": "old", "CLAUDE_CODE_OAUTH_TOKEN": "oauth", "CLAUDE_CODE_USE_BEDROCK": "1", "NO_PROXY": "localhost"}
        with patch.dict(os.environ, environment), patch.object(route, "native_binary", return_value="/native/claude"):
            args, env = route.api_launch("claude", ["--model", "explicit-model", "literal $(echo nope)"])
            self.assertEqual(os.environ["ANTHROPIC_API_KEY"], "old")
        self.assertEqual(args, ["/native/claude", "--model", "provider-default", "--model", "explicit-model", "literal $(echo nope)"])
        self.assertEqual(env["ANTHROPIC_BASE_URL"], "https://claude.example.test")
        self.assertEqual(env["ANTHROPIC_AUTH_TOKEN"], "test-secret-only")
        self.assertNotIn("ANTHROPIC_API_KEY", env)
        self.assertNotIn("CLAUDE_CODE_OAUTH_TOKEN", env)
        self.assertNotIn("CLAUDE_CODE_USE_BEDROCK", env)
        self.assertEqual(env["NO_PROXY"], "localhost,claude.example.test")
        self.assertNotIn("test-secret-only", repr(args))

    def test_codex_launch_injects_isolated_provider_and_keeps_user_args(self):
        row = self.make_provider(codex_model="gateway-model")
        route.select_provider("codex", row["id"])
        with patch.object(route, "native_binary", return_value="/native/codex"):
            args, env = route.api_launch("codex", ["-m", "user-model", "resume", "--last"])
        self.assertEqual(args[-4:], ["-m", "user-model", "resume", "--last"])
        self.assertIn('base_url = "https://codex.example.test/v1"', args[2])
        self.assertIn('env_key = "AI_ROUTE_API_KEY"', args[2])
        self.assertIn('requires_openai_auth = false', args[2])
        self.assertIn("model_provider=\"ai_route_" + row["id"] + "\"", args)
        self.assertEqual(env["AI_ROUTE_API_KEY"], "test-secret-only")
        self.assertNotIn("test-secret-only", repr(args))

    def test_cli_accepts_secret_on_stdin_and_returns_only_public_data(self):
        env = dict(os.environ, AI_ROUTE_HOME=str(self.root))
        cli = [sys.executable, "-B", str(Path(__file__).with_name("route.py")), "providers"]
        result = subprocess.run(cli + ["save"], input=json.dumps({"name": "CLI", "codex_url": "https://example.test/v1", "api_key": "stdin-secret"}), text=True, capture_output=True, env=env)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertNotIn("stdin-secret", result.stdout + result.stderr)
        saved = json.loads(result.stdout)
        self.assertTrue(saved["has_key"])
        self.assertEqual(route.key_path(saved["id"]).read_text(), "stdin-secret")


if __name__ == "__main__":
    unittest.main()
