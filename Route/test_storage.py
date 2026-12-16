import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from contextlib import closing
from unittest.mock import patch

import storage


class StorageTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="Rex Test ")
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        self.config = storage.config(self.home)
        self.old = self.home / ".config/ai-route"
        self.previous = self.home / ".cache/ai-route"
        self.cache = storage.cache(self.home)
        self.state = storage.state(self.home)

    def test_private_endpoints(self):
        with patch.object(storage, "HOME", self.home):
            self.assertEqual(storage.local_endpoints(), {})
            self.config.mkdir(parents=True)
            path = self.config / "local-endpoints.json"
            path.write_text('{"nikki_host":"10.23.42.1"}')
            path.chmod(0o644)
            self.assertEqual(storage.local_endpoints(), {})
            path.chmod(0o600)
            self.assertEqual(storage.local_endpoints()["nikki_host"],"10.23.42.1")

    def legacy(self):
        (self.old / "keys").mkdir(parents=True)
        (self.old / "keys/test.key").write_text("fixture")
        (self.old / "config.json").write_text('{"claude":"native"}')
        (self.previous / "claude").mkdir(parents=True)
        (self.previous / "claude/test.json").write_text("{}")

    def cli(self, *args):
        return subprocess.Popen([sys.executable, "-E", "-B", str(Path(__file__).with_name("route.py")), *args],
                                env=dict(os.environ, AI_ROUTE_HOME=str(self.home)), stdout=subprocess.PIPE, text=True)

    def test_clean_install(self):
        self.assertIsNone(storage.prepare(self.home))
        self.assertFalse(self.old.exists() or self.previous.exists())
        for path in (self.config, self.state, self.cache / "claude"):
            self.assertEqual(path.stat().st_mode & 0o777, 0o700)
        with self.cli("providers","list") as cli:
            self.assertEqual(json.loads(cli.communicate()[0])["providers"], [])
        self.assertTrue((self.config / "providers.json").is_file())

    def test_legacy_data_and_open_database(self):
        self.legacy()
        key = self.old / "keys/test.key"
        key.chmod(0o600)
        before = key.stat().st_ino
        db_path = self.previous / "history.sqlite"
        with closing(sqlite3.connect(db_path)) as live:
            live.execute("CREATE TABLE test (n)")
            live.execute("INSERT INTO test VALUES (1)")
            live.commit()
            backup = storage.prepare(self.home)
            live.execute("INSERT INTO test VALUES (2)")
            live.commit()
            for file, count in [(backup / "RouteState/history.sqlite", 1), (self.state / "history.sqlite", 2)]:
                with closing(sqlite3.connect(file)) as db:
                    self.assertEqual(db.execute("SELECT count(*) FROM test").fetchone()[0], count)
        self.assertEqual(backup.stat().st_mode & 0o777, 0o700)
        self.assertEqual((backup / "Route/keys/test.key").read_text(), "fixture")
        self.assertEqual(before, (self.config / "keys/test.key").stat().st_ino)
        self.assertEqual(key.stat().st_mode & 0o777, 0o600)
        self.assertTrue(self.old.is_symlink() and self.previous.is_symlink())
        self.assertTrue((self.cache / "claude/test.json").samefile(self.previous / "claude/test.json"))
        (self.old / "config.json").write_text("{}")
        self.assertEqual((self.config / "config.json").read_text(), "{}")
        self.assertIsNone(storage.prepare(self.home))
        (self.cache / "claude/test.json").unlink()
        (self.cache / "claude").rmdir()
        storage.prepare(self.home)
        self.assertTrue((self.previous / "claude").is_dir())

    def test_two_cli_starts(self):
        self.legacy()
        with self.cli("storage") as first, self.cli("storage") as second:
            replies = [json.loads(p.communicate(timeout=12)[0]) for p in (first, second)]
            self.assertEqual([first.returncode,second.returncode], [0,0])
            self.assertEqual(sum(bool(r["backup"]) for r in replies), 1)

    def test_conflict_before_any_move(self):
        self.legacy()
        self.state.mkdir(parents=True)
        with self.assertRaises(ValueError):
            storage.prepare(self.home)
        self.assertFalse(self.old.is_symlink())
        self.assertFalse(self.config.exists())

    def test_recover_between_moves(self):
        self.legacy()
        swap = storage._swap
        def stop(old, new):
            if old == self.previous:
                new.symlink_to(new)
                raise OSError("interrupted")
            swap(old, new)
        with patch.object(storage, "_swap", stop), self.assertRaises(OSError):
            storage.prepare(self.home)
        self.assertTrue(self.old.is_symlink())
        self.assertEqual((self.old / "keys/test.key").read_text(), "fixture")
        storage.prepare(self.home)
        self.assertTrue(self.previous.samefile(self.state))

    def test_foreign_link(self):
        self.old.parent.mkdir()
        self.old.symlink_to(self.home)
        with self.assertRaises(ValueError):
            storage.prepare(self.home)
        self.assertTrue(self.old.samefile(self.home))

    def test_no_writes_on_backup_failure(self):
        self.legacy()
        with patch.object(storage, "_backup", side_effect=OSError), self.assertRaises(OSError):
            storage.prepare(self.home)
        self.assertFalse(self.old.is_symlink())
        self.assertFalse(self.previous.is_symlink())
        self.assertFalse(self.config.exists())
