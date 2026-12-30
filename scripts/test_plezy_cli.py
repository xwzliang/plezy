import io
import json
import socket
import sys
import tempfile
import threading
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import plezy_cli  # noqa: E402


class _MockUnixServer:
    def __init__(self, path: Path, handler):
        self.path = path
        self.handler = handler
        self.received = []
        self._sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self._sock.bind(str(path))
        self._sock.listen(5)
        self._stop = False
        self._thread = threading.Thread(target=self._serve, daemon=True)

    def __enter__(self):
        self._thread.start()
        return self

    def __exit__(self, *args):
        self._stop = True
        try:
            self._sock.close()
        except OSError:
            pass
        if self.path.exists():
            self.path.unlink()

    def _serve(self):
        while not self._stop:
            try:
                conn, _ = self._sock.accept()
            except OSError:
                break
            with conn:
                raw = conn.recv(65536).decode("utf-8").strip()
                if not raw:
                    continue
                req = json.loads(raw)
                self.received.append(req)
                resp = self.handler(req)
                conn.sendall((json.dumps(resp) + "\n").encode("utf-8"))


class PlezyCliTests(unittest.TestCase):
    def test_normalize_argv_shorthand(self):
        self.assertEqual(plezy_cli.normalize_argv(["breaking bad"]), ["play", "breaking bad"])
        self.assertEqual(plezy_cli.normalize_argv(["--newest", "frieren"]), ["play", "--newest", "frieren"])
        self.assertEqual(plezy_cli.normalize_argv(["search", "frier"]), ["search", "frier"])
        self.assertEqual(plezy_cli.normalize_argv(["play", "frieren"]), ["play", "frieren"])
        self.assertEqual(plezy_cli.normalize_argv(["--help"]), ["--help"])

    def test_build_deep_link(self):
        uri = plezy_cli.build_deep_link("Breaking Bad", mode="newest", server="s1", profile="Kids")
        self.assertTrue(uri.startswith("plezy://play?"))
        self.assertIn("type=show", uri)
        self.assertIn("title=Breaking+Bad", uri)
        self.assertIn("mode=newest", uri)
        self.assertIn("server=s1", uri)
        self.assertIn("profile=Kids", uri)
        self.assertIn("fullscreen=1", uri)
        windowed_uri = plezy_cli.build_deep_link("Breaking Bad", fullscreen=False)
        self.assertNotIn("fullscreen=", windowed_uri)

    def test_play_over_unix_socket(self):
        with tempfile.TemporaryDirectory(prefix="pz-") as tmp:
            sock_path = Path(tmp) / "cli.sock"

            def handler(req):
                if req["command"] == "ping":
                    return {"ok": True, "action": "ping", "ready": True}
                return {
                    "ok": True,
                    "action": "play",
                    "mode": req["mode"],
                    "show": {"id": "bb", "title": "Breaking Bad", "year": 2008, "serverName": "Home", "score": 0.91},
                    "episode": {"id": "e5", "title": "Breakage", "season": 2, "episode": 5, "code": "S02E05"},
                }

            stdout = io.StringIO()
            with _MockUnixServer(sock_path, handler) as srv:
                with redirect_stdout(stdout):
                    code = plezy_cli.run(["brkng", "bd", "--newest", "--socket", str(sock_path), "--no-launch"])

            self.assertEqual(code, 0)
            play_req = [r for r in srv.received if r["command"] == "play"][0]
            self.assertEqual(play_req["query"], "brkng bd")
            self.assertEqual(play_req["mode"], "newest")
            self.assertTrue(play_req["fullscreen"])
            self.assertIn('Playing: Breaking Bad (2008) [Home] — S02E05 "Breakage"', stdout.getvalue())

    def test_windowed_flag_disables_fullscreen(self):
        with tempfile.TemporaryDirectory(prefix="pz-") as tmp:
            sock_path = Path(tmp) / "cli.sock"

            def handler(req):
                if req["command"] == "ping":
                    return {"ok": True, "action": "ping", "ready": True}
                return {
                    "ok": True,
                    "action": "play",
                    "mode": req["mode"],
                    "fullscreen": req["fullscreen"],
                    "show": {"id": "bb", "title": "Breaking Bad"},
                    "episode": {"id": "e1", "title": "Pilot", "code": "S01E01"},
                }

            with _MockUnixServer(sock_path, handler) as srv:
                with redirect_stdout(io.StringIO()):
                    code = plezy_cli.run(["Breaking", "Bad", "--windowed", "--socket", str(sock_path), "--no-launch"])

            self.assertEqual(code, 0)
            play_req = [r for r in srv.received if r["command"] == "play"][0]
            self.assertFalse(play_req["fullscreen"])

    def test_not_found_returns_nonzero_and_prints_error(self):
        with tempfile.TemporaryDirectory(prefix="pz-") as tmp:
            sock_path = Path(tmp) / "cli.sock"

            def handler(req):
                if req["command"] == "ping":
                    return {"ok": True, "action": "ping", "ready": True}
                return {"ok": False, "error": "not_found", "message": 'No series matched "zzzz".', "matches": []}

            stderr = io.StringIO()
            with _MockUnixServer(sock_path, handler):
                with redirect_stderr(stderr):
                    code = plezy_cli.run(["zzzz", "--socket", str(sock_path), "--no-launch"])

            self.assertEqual(code, 1)
            self.assertIn('No series matched "zzzz".', stderr.getvalue())

    def test_profile_routes_through_deep_link(self):
        with mock.patch.object(plezy_cli, "open_deep_link") as mock_open:
            stdout = io.StringIO()
            with redirect_stdout(stdout):
                code = plezy_cli.run(["Frieren", "--profile", "Kids"])
            self.assertEqual(code, 0)
            mock_open.assert_called_once()
            self.assertIn("profile=Kids", mock_open.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
