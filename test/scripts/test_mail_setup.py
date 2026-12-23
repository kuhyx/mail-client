"""Runs scripts/mail_setup.py with stand-ins for every program it calls."""

import contextlib
import io
import json
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).parents[2] / "scripts" / "mail_setup.py"
REFUSED = 'Password: {"error":"Gmail refused the password."}'


class World:
    """Plays mail-client, xclip and adb; answers like the real ones."""

    def __init__(self):
        self.accounts, self.box, self.calls, self.fail = [], {}, [], {}
        self.marks = []  # What is marked, one entry per look; None hangs.
        self.plugged = [True]
        self.arrives, self.changes = True, False

    def run(self, command, input=None, **_):
        self.calls.append(command)
        program, *args = command
        code, out, err = getattr(self, program.replace("-", "_"))(args, input)
        return subprocess.CompletedProcess(command, code, out, err)

    def adb(self, args, _):
        return (0 if self.plugged.pop(0) else 1), "", ""

    def xclip(self, args, _):
        if args[-1] == "-i" or args[1] == "clipboard":
            return 0, b"", b""
        mark = self.marks.pop(0)
        if mark is None:
            raise subprocess.TimeoutExpired("xclip", 3)
        return 0, mark.encode(), b""

    def mail_client(self, args, text):
        name = args[0]
        if name in self.fail:
            if self.fail[name] is None:
                raise subprocess.TimeoutExpired("mail-client", 180)
            return 1, "", self.fail[name]
        email = args[2] if name in ("send", "list", "read") else args[-1]
        if name == "accounts":
            return 0, json.dumps([{"email": email} for email in self.accounts]), ""
        if name == "add":
            if text.strip() != "abcdefghijklmnop":
                return 1, "", REFUSED
            self.accounts.append(email)
        if name == "send" and self.arrives:
            self.box[email] = {"id": "inbox:1", "subject": args[-1], "text": "" if self.changes else text}
        if name == "list":
            other = {"id": "inbox:0", "subject": "Lunch"}
            return 0, json.dumps({"messages": [other, *filter(None, [self.box.get(email)])]}), ""
        if name == "read":
            return 0, json.dumps(self.box[email]), ""
        return 0, "", ""


class MailSetupTest(unittest.TestCase):
    def setUp(self):
        self.world = World()
        self.tools = {"xclip"}
        self.pages = []
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def start(self, *args, answers=()):
        """The exit code, and what was printed in self.said."""
        said = io.StringIO()
        with (
            mock.patch("subprocess.run", self.world.run),
            mock.patch("subprocess.Popen", lambda command, **_: self.pages.append(command[-1])),
            mock.patch("shutil.which", lambda name: name if name in self.tools else None),
            mock.patch("time.sleep"),
            mock.patch("builtins.input", side_effect=[*answers, EOFError]),
            mock.patch.object(sys, "argv", ["mail_setup.py", *map(str, args)]),
            contextlib.redirect_stdout(said),
            self.assertRaises(SystemExit) as end,
        ):
            runpy.run_path(str(SCRIPT), run_name="__main__")
        self.said = said.getvalue()
        return end.exception.code

    def called(self, name):
        return [call[1:] for call in self.world.calls if call[:2] == ["mail-client", name]]

    def test_picks_app_passwords_up_and_proves_every_account(self):
        fresh = "abcd\u00a0efgh\u00a0ijkl\u00a0mnop"
        stale = "olda oldb oldc oldd"
        self.world.marks = [stale, stale, None, "some text", "wrongwrongwrongw", fresh]
        report = self.folder / "new" / "report.json"
        code = self.start("--phone", "--report", report, "Me@gmail.com", "me@proton.me")
        self.assertEqual(code, 0, self.said)
        self.assertEqual(self.pages, ["https://myaccount.google.com/apppasswords?authuser=me@gmail.com"])
        self.assertIn("✗ Gmail refused the password.\n  ✓ me@gmail.com is in", self.said)
        self.assertEqual(len(self.called("add")), 2)
        self.assertIn(["xclip", "-selection", "primary", "-i"], self.world.calls)
        self.assertEqual(self.called("setup"), [["setup", "--phone", "Me@gmail.com", "me@proton.me"]])
        ok = {"me@gmail.com": "ok", "me@proton.me": "ok"}
        self.assertEqual(json.loads(report.read_text()), {"phone": True, "accounts": ok})
        self.assertNotIn("abcd", self.said)

    def test_takes_any_domain_and_skips_what_is_done(self):
        self.world.accounts = ["me@firm.com"]
        self.assertEqual(self.start(answers=["Gmail:me@firm.com proton:me@home.org"]), 0)
        self.assertEqual(self.pages, [])
        self.assertEqual(self.called("setup"), [["setup", "Gmail:me@firm.com", "proton:me@home.org"]])
        self.assertIn("✓ me@home.org sends and reads", self.said)

    def test_leaves_the_password_to_mail_client_without_xclip(self):
        self.tools.clear()
        self.assertEqual(self.start("me@gmail.com"), 0)
        self.assertEqual((self.pages, self.called("add")), ([], []))

    def test_reuses_a_password_only_when_allowed_and_for_its_own_address(self):
        self.tools.clear()
        file = self.folder / "account.json"
        self.start("--reuse", file, "me@gmail.com")
        file.write_text(json.dumps({"address": "Me@gmail.com", "password": "abcdefghijklmnop"}))
        self.start("--reuse", file, "other@gmail.com")
        self.start("--reuse", file, "me@gmail.com", answers=["n"])
        self.assertEqual(self.called("add"), [])
        self.assertEqual(self.start("--reuse", file, "me@gmail.com", answers=[""]), 0)
        self.assertEqual(self.world.accounts, ["me@gmail.com"])

    def test_asks_for_the_phone(self):
        self.world.plugged = [False, True]
        self.start("--phone", "me@proton.me", answers=[""])
        self.world.plugged = [False]
        self.start("--phone", "me@proton.me", answers=["s"])
        self.assertEqual(self.called("setup"), [["setup", "--phone", "me@proton.me"], ["setup", "me@proton.me"]])

    def test_says_what_failed(self):
        for name, problem, said in [
            ("accounts", "keyring locked", "mail-client: keyring locked"),
            ("setup", "", "Not finished."),
            ("send", '{"error":"no route"}', "✗ me@proton.me: sending failed: no route"),
            ("list", None, "listing failed: no answer within 3 minutes"),
            ("read", "", "reading failed: no reason given"),
        ]:
            with self.subTest(name):
                self.world.fail = {name: problem}
                self.assertEqual(self.start("me@proton.me"), 1)
                self.assertIn(said, self.said)

    def test_notices_a_lost_or_changed_mail(self):
        self.world.changes = True
        self.assertEqual(self.start("me@proton.me"), 1)
        self.assertIn("the text came back changed", self.said)
        self.world.box.clear()
        self.world.arrives = False
        self.assertEqual(self.start("me@proton.me"), 1)
        self.assertIn("sent, but it did not arrive", self.said)

    def test_stops_politely(self):
        self.assertEqual(self.start(answers=["  "]), 1)
        self.assertIn("Stopped.", self.start())


if __name__ == "__main__":
    unittest.main()
