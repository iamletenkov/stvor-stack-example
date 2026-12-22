import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from server import Database


class DatabaseTests(unittest.TestCase):
    def test_password_is_given_by_private_file_and_escaped(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "secret"
            path.write_text("demo:pass\\word\n", encoding="utf-8")
            observed = []

            def execute(args, **kwargs):
                passwd = Path(kwargs["env"]["PGPASSFILE"])
                observed.append(passwd)
                self.assertEqual(passwd.stat().st_mode & 0o777, 0o600)
                self.assertEqual(passwd.read_text(), "db:5432:demo:demo:demo\\:pass\\\\word\n")
                self.assertNotIn("PGPASSWORD", kwargs["env"])
                self.assertIn("--host=db", args)
                self.assertNotIn("demo:pass\\word", str(args))
                return subprocess.CompletedProcess(args, 0, stdout="17\n")

            with patch.dict(os.environ, {"PGPASSWORD": "ignore"}), patch("server.subprocess.run", side_effect=execute):
                self.assertEqual(Database(path).query("SELECT 17"), "17")
            self.assertFalse(observed[0].exists())

    def test_missing_secret_fails_without_calling_psql(self):
        with tempfile.TemporaryDirectory() as tmp, patch("server.subprocess.run") as execute:
            with self.assertRaises(OSError):
                Database(Path(tmp) / "missing").query("SELECT 1")
            execute.assert_not_called()

    def test_controls_in_password_are_refused(self):
        with tempfile.TemporaryDirectory() as tmp, patch("server.subprocess.run") as execute:
            path = Path(tmp) / "secret"
            path.write_text("first\nsecond", encoding="utf-8")
            with self.assertRaises(ValueError):
                Database(path).query("SELECT 1")
            execute.assert_not_called()
