#!/usr/bin/env python3
"""Command-line interface for Plezy.

Finds a TV series with fuzzy name matching and plays its next/latest unwatched
episode inside the Plezy GUI application.

Examples:
    plezy "breaking bad"
    plezy "brkng bd"
    plezy play "frieren" --newest
    plezy search "frier"
    plezy "frieren" --dry-run
"""

from __future__ import annotations

import argparse
import json
import os
import socket
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path
from typing import Any

SOCKET_FILENAME = "cli.sock"
MACOS_APP = Path("/Applications/Plezy.app")
DEFAULT_TIMEOUT = 30.0
LAUNCH_WAIT_SECONDS = 25.0


def default_socket_path() -> Path:
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support/com.edde746.plezy" / SOCKET_FILENAME
    xdg = os.environ.get("XDG_DATA_HOME")
    base = Path(xdg) if xdg else Path.home() / ".local/share"
    return base / "com.edde746.plezy" / SOCKET_FILENAME


def send_ipc_request(
    payload: dict[str, Any],
    socket_path: Path,
    timeout: float = DEFAULT_TIMEOUT,
) -> dict[str, Any]:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(timeout)
        sock.connect(str(socket_path))
        sock.sendall((json.dumps(payload) + "\n").encode("utf-8"))
        chunks: list[bytes] = []
        while True:
            data = sock.recv(65536)
            if not data:
                break
            chunks.append(data)
            if b"\n" in data:
                break
    raw = b"".join(chunks).decode("utf-8").strip()
    if not raw:
        raise RuntimeError("Empty response from Plezy GUI.")
    first_line = raw.splitlines()[0]
    response = json.loads(first_line)
    if not isinstance(response, dict):
        raise RuntimeError("Unexpected response format from Plezy GUI.")
    return response


def build_deep_link(
    query: str,
    *,
    mode: str = "next",
    server: str | None = None,
    profile: str | None = None,
    fullscreen: bool = True,
) -> str:
    params: dict[str, str] = {"type": "show", "title": query}
    if mode != "next":
        params["mode"] = mode
    if server:
        params["server"] = server
    if profile:
        params["profile"] = profile
    if fullscreen:
        params["fullscreen"] = "1"
    return "plezy://play?" + urllib.parse.urlencode(params)


def launch_gui_app() -> None:
    if sys.platform == "darwin":
        if MACOS_APP.exists():
            subprocess.run(["open", "-a", str(MACOS_APP)], check=True)
        else:
            subprocess.run(["open", "-a", "Plezy"], check=True)
    else:
        raise FileNotFoundError("Auto-launching the Plezy GUI is currently supported on macOS.")


def open_deep_link(uri: str) -> None:
    if sys.platform == "darwin":
        subprocess.run(["open", uri], check=True)
    else:
        subprocess.run(["xdg-open", uri], check=True)


def wait_for_socket(socket_path: Path, wait_seconds: float = LAUNCH_WAIT_SECONDS) -> bool:
    deadline = time.monotonic() + wait_seconds
    while time.monotonic() < deadline:
        if socket_path.exists():
            try:
                resp = send_ipc_request({"command": "ping"}, socket_path, timeout=2.0)
                if resp.get("ok") and resp.get("ready"):
                    return True
            except (OSError, RuntimeError, json.JSONDecodeError):
                pass
        time.sleep(0.25)
    return False


def format_episode_label(episode: dict[str, Any] | None) -> str:
    if not episode:
        return ""
    code = episode.get("code")
    title = episode.get("title") or ""
    if code and title:
        return f'{code} "{title}"'
    return code or title


def format_show_label(show: dict[str, Any] | None) -> str:
    if not show:
        return ""
    title = show.get("title") or show.get("id") or ""
    year = show.get("year")
    server = show.get("serverName") or show.get("serverId")
    parts = [f"{title} ({year})" if year else str(title)]
    if server:
        parts.append(f"[{server}]")
    return " ".join(parts)


def print_matches(matches: list[dict[str, Any]], stream: Any = sys.stdout) -> None:
    for idx, item in enumerate(matches, start=1):
        score = item.get("score")
        score_text = f"{score:.2f}" if isinstance(score, (int, float)) else "?"
        print(f"  {idx}. {format_show_label(item)} (score {score_text})", file=stream)


def normalize_argv(argv: list[str]) -> list[str]:
    """Allow `plezy "breaking bad"` as shorthand for `plezy play "breaking bad"`."""
    if not argv:
        return argv
    known = {"play", "search", "ping", "-h", "--help"}
    for token in argv:
        if token == "--":
            break
        if token in ("-h", "--help"):
            return argv
        if token.startswith("-"):
            continue
        if token in known:
            return argv
        return ["play", *argv]
    return argv


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="plezy",
        description="Fuzzy-match a TV series and play its unwatched episode in the Plezy GUI.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    play = sub.add_parser("play", help="Play the next/latest unwatched episode of a series in the GUI.")
    play.add_argument("query", nargs="+", help="Series name (fuzzy match supported).")
    mode_group = play.add_mutually_exclusive_group()
    mode_group.add_argument(
        "--newest",
        "--latest",
        dest="mode",
        action="store_const",
        const="newest",
        help="Play the highest-numbered / most recently aired unwatched episode instead of Next Up.",
    )
    mode_group.add_argument(
        "--shuffle",
        dest="mode",
        action="store_const",
        const="shuffle",
        help="Shuffle episodes of the matched series.",
    )
    play.set_defaults(mode="next")
    play.add_argument("--server", help="Restrict matching to a specific server ID.")
    play.add_argument("--profile", help="Switch to this profile before playing (uses plezy:// link).")
    play.add_argument(
        "--windowed",
        "--no-fullscreen",
        dest="fullscreen",
        action="store_false",
        default=True,
        help="Start playback in a window instead of fullscreen.",
    )
    play.add_argument("--dry-run", action="store_true", help="Show the matched series and episode without playing.")
    play.add_argument("--limit", type=int, default=5, help="Max fuzzy match candidates returned.")
    play.add_argument("--json", action="store_true", help="Output raw JSON response.")
    play.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="IPC timeout in seconds.")
    play.add_argument("--no-launch", action="store_true", help="Fail instead of launching Plezy if not running.")
    play.add_argument("--socket", type=Path, default=default_socket_path(), help=argparse.SUPPRESS)

    search = sub.add_parser("search", help="List fuzzy-matched series from connected servers.")
    search.add_argument("query", nargs="+", help="Series name (fuzzy match supported).")
    search.add_argument("--server", help="Restrict matching to a specific server ID.")
    search.add_argument("--limit", type=int, default=10, help="Max fuzzy match candidates returned.")
    search.add_argument("--json", action="store_true", help="Output raw JSON response.")
    search.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="IPC timeout in seconds.")
    search.add_argument("--no-launch", action="store_true", help="Fail instead of launching Plezy if not running.")
    search.add_argument("--socket", type=Path, default=default_socket_path(), help=argparse.SUPPRESS)

    ping = sub.add_parser("ping", help="Check whether the Plezy GUI IPC server is ready.")
    ping.add_argument("--json", action="store_true", help="Output raw JSON response.")
    ping.add_argument("--socket", type=Path, default=default_socket_path(), help=argparse.SUPPRESS)

    return parser


def _ensure_gui_ready(socket_path: Path, *, allow_launch: bool) -> bool:
    if socket_path.exists():
        try:
            resp = send_ipc_request({"command": "ping"}, socket_path, timeout=2.0)
            if resp.get("ok") and resp.get("ready"):
                return True
        except (OSError, RuntimeError, json.JSONDecodeError):
            pass

    if not allow_launch:
        return False

    launch_gui_app()
    return wait_for_socket(socket_path)


def run(argv: list[str] | None = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    if not raw_argv:
        build_parser().print_help()
        return 2

    args = build_parser().parse_args(normalize_argv(raw_argv))
    socket_path: Path = args.socket

    if args.command == "ping":
        try:
            resp = send_ipc_request({"command": "ping"}, socket_path, timeout=2.0)
        except (OSError, RuntimeError, json.JSONDecodeError) as exc:
            if args.json:
                print(json.dumps({"ok": False, "error": "not_running", "message": str(exc)}))
            else:
                print(f"Plezy GUI is not reachable ({socket_path}): {exc}", file=sys.stderr)
            return 1
        if args.json:
            print(json.dumps(resp))
        else:
            print("ready" if resp.get("ready") else "starting")
        return 0 if resp.get("ok") else 1

    query = " ".join(args.query).strip()
    if not query:
        print("Error: series name cannot be empty.", file=sys.stderr)
        return 2

    # When a profile switch is requested for play, route through plezy:// so the
    # GUI handles profile selection/PIN prompting before resolving the title.
    if args.command == "play" and args.profile and not args.dry_run:
        uri = build_deep_link(
            query,
            mode=args.mode,
            server=args.server,
            profile=args.profile,
            fullscreen=bool(args.fullscreen),
        )
        open_deep_link(uri)
        if args.json:
            print(json.dumps({"ok": True, "action": "deep_link", "uri": uri}))
        else:
            print(f"Opened in Plezy: {uri}")
        return 0

    try:
        ready = _ensure_gui_ready(socket_path, allow_launch=not args.no_launch)
    except Exception as exc:
        print(f"Error launching Plezy GUI: {exc}", file=sys.stderr)
        return 1

    if not ready:
        # Fallback to plezy:// for play requests when the socket did not come up
        # (e.g. cold launch of an older installed app bundle).
        if args.command == "play" and not args.dry_run and not args.no_launch:
            uri = build_deep_link(query, mode=args.mode, server=args.server, fullscreen=bool(args.fullscreen))
            try:
                open_deep_link(uri)
                if args.json:
                    print(json.dumps({"ok": True, "action": "deep_link", "uri": uri}))
                else:
                    print(f"Opened in Plezy (deep link fallback): {uri}")
                return 0
            except Exception as exc:
                print(f"Error opening Plezy deep link: {exc}", file=sys.stderr)
                return 1
        print(
            f"Plezy GUI is not ready at {socket_path}. Start Plezy (with a profile active) and try again.",
            file=sys.stderr,
        )
        return 1

    payload: dict[str, Any] = {
        "command": args.command,
        "query": query,
        "limit": args.limit,
    }
    if args.server:
        payload["server"] = args.server
    if args.command == "play":
        payload["mode"] = args.mode
        payload["dryRun"] = bool(args.dry_run)
        payload["fullscreen"] = bool(args.fullscreen)

    try:
        resp = send_ipc_request(payload, socket_path, timeout=args.timeout)
    except (OSError, RuntimeError, json.JSONDecodeError) as exc:
        print(f"Error communicating with Plezy GUI: {exc}", file=sys.stderr)
        return 1

    if args.json:
        print(json.dumps(resp, ensure_ascii=False))
        return 0 if resp.get("ok") else 1

    if not resp.get("ok"):
        print(f"Error: {resp.get('message') or resp.get('error') or 'Unknown error'}", file=sys.stderr)
        matches = resp.get("matches")
        if isinstance(matches, list) and matches:
            print("Closest matches:", file=sys.stderr)
            print_matches(matches, stream=sys.stderr)
        return 1

    if args.command == "search":
        matches = resp.get("matches") or []
        if not matches:
            print(f'No series matched "{query}".')
            return 1
        print(f'Matches for "{query}":')
        print_matches(matches)
        return 0

    show = resp.get("show")
    episode = resp.get("episode")
    mode = resp.get("mode", "next")
    prefix = "Would play" if args.dry_run else "Playing"
    if mode == "shuffle":
        print(f"{prefix} (shuffle): {format_show_label(show)}")
    else:
        ep_label = format_episode_label(episode)
        print(f"{prefix}: {format_show_label(show)} — {ep_label}" if ep_label else f"{prefix}: {format_show_label(show)}")
    return 0


if __name__ == "__main__":
    sys.exit(run())
