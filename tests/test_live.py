"""Opt-in acceptance against the configured Rex server; only own sessions are closed."""
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
REX = os.environ.get("REX_BIN") or shutil.which("rex") or str(
    Path.home() / "Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
)


def run(*args):
    return subprocess.check_output([REX, "--autostart=false", *args], text=True, timeout=15)


@unittest.skipUnless(os.environ.get("REX_LIVE_TEST") == "1", "requires configured plugin and live opt-in")
class LiveNumbering(unittest.TestCase):
    def offset(self, session):
        if os.environ.get("REX_TAB_SCOPE") != "global":
            return 0
        offset = 0
        for item in json.loads(run("ls", "--json"))["sessions"]:
            if item["session_id"] == session:
                return offset
            view = json.loads(run("session", "inspect", item["session_id"], "--json"))
            offset += len(view["windows"])
        self.fail(f"session missing: {session}")

    def wait_labels(self, session, expected):
        offset = self.offset(session)
        expected = [f"{offset + i}. {title}" for i, title in enumerate(expected)]
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            view = json.loads(run("session", "inspect", session, "--json"))
            labels = [w["label"] for w in view["windows"]]
            if labels == expected:
                return
            time.sleep(0.1)
        self.assertEqual(labels, expected)

    def test_title_recovers_when_foreground_program_exits(self):
        created = json.loads(run("new", "rex-tabnum-process-acceptance", "--json", "--shell=none",
                                 "--", "/bin/bash", "--noprofile", "--norc", "-i"))
        session = created["session_id"]
        self.addCleanup(run, "kill", session)
        block = created["initial_windows"][0]["block_ids"][0]
        target = ("-s", session, "-b", block)
        command = shlex.join([shutil.which("python3"), str(ROOT / "tests/title_fixture.py")])

        run("send", *target, command)
        run("send-key", *target, "enter")
        self.wait_labels(session, ["dynamic-alpha"])
        run("send", *target, "user@server")
        run("send-key", *target, "enter")
        self.wait_labels(session, ["user@server"])
        run("send-key", *target, "ctrl+d")
        self.wait_labels(session, ["bash"])

        # The child did not clear its title. The label changed because its owner exited.
        title = json.loads(run("do", *target, "com.superlogical.terminal.title", "--json"))
        self.assertEqual(title["title"], "user@server")

    def create_session(self, name):
        created = json.loads(run("new", name, "--json", "--shell=none",
                                 "--", shutil.which("python3"), str(ROOT / "tests/title_fixture.py")))
        self.addCleanup(run, "kill", created["session_id"])
        return created

    def test_session_order(self):
        first = self.create_session("rex-tabnum-first")["session_id"]
        second = self.create_session("rex-tabnum-second")["session_id"]
        self.wait_labels(first, ["dynamic-alpha"])
        self.wait_labels(second, ["dynamic-alpha"])
        run("session", "move", second, "--before", first)
        self.wait_labels(first, ["dynamic-alpha"])
        self.wait_labels(second, ["dynamic-alpha"])

    def test_titles_create_close_and_reload(self):
        created = self.create_session("rex-tabnum-acceptance")
        session = created["session_id"]
        status = json.loads(run("do", "-s", session, "rexpack_events_control", "op=status"))
        self.assertEqual(status["state"], "running", status)
        block = created["initial_windows"][0]["block_ids"][0]

        self.wait_labels(session, ["dynamic-alpha"])
        run("send", "-s", session, "-b", block, "9. 中文 title")
        run("send-key", "-s", session, "-b", block, "enter")
        self.wait_labels(session, ["9. 中文 title"])
        second = json.loads(run("window", "new", "-s", session, "Second", "--focus=false",
                                "--json", "--shell=none", "--", shutil.which("python3"),
                                str(ROOT / "tests/title_fixture.py")))
        self.wait_labels(session, ["9. 中文 title", "dynamic-alpha"])
        run("window", "close", "-s", session, created["initial_windows"][0]["window_id"])
        self.wait_labels(session, ["dynamic-alpha"])
        run("config", "reload")
        time.sleep(2)
        run("send", "-s", session, "-b", second["block_ids"][0], "⠼ building")
        run("send-key", "-s", session, "-b", second["block_ids"][0], "enter")
        self.wait_labels(session, ["building"])
        run("send", "-s", session, "-b", second["block_ids"][0], "after-reload")
        run("send-key", "-s", session, "-b", second["block_ids"][0], "enter")
        self.wait_labels(session, ["after-reload"])
        self.assertEqual(json.loads(run("do", "-s", session, "rexpack_events_control", "op=status"))["state"], "running")


if __name__ == "__main__":
    unittest.main()
