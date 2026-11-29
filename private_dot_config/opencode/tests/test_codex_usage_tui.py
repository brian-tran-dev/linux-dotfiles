"""Real isolated OpenCode sidebar/footer/socket smoke test. No login or inference."""

import codecs
from datetime import datetime, timedelta, timezone
import fcntl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import pty
import re
import select
import shutil
import signal
import socket
import struct
import subprocess
import tempfile
import termios
import threading
import time


class FixtureModel(BaseHTTPRequestHandler):
    """Local fake Responses endpoint to seed real context usage without paid inference."""

    def log_message(self, *_args):
        pass

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        text = "Local quota layout fixture."
        item = {"id": "msg_layout", "type": "message", "role": "assistant", "status": "completed",
                "content": [{"type": "output_text", "text": text, "annotations": []}]}
        events = [
            {"type": "response.created", "response": {"id": "resp_layout", "status": "in_progress", "output": []}},
            {"type": "response.output_item.added", "output_index": 0,
             "item": {**item, "status": "in_progress", "content": []}},
            {"type": "response.output_text.delta", "item_id": item["id"], "output_index": 0,
             "content_index": 0, "delta": text},
            {"type": "response.output_text.done", "item_id": item["id"], "output_index": 0,
             "content_index": 0, "text": text},
            {"type": "response.output_item.done", "output_index": 0, "item": item},
            {"type": "response.completed", "response": {
                "id": "resp_layout", "object": "response", "status": "completed", "output": [item],
                "usage": {"input_tokens": 87000, "output_tokens": 1, "total_tokens": 87001}}},
        ]
        body = "".join(f"event: {event['type']}\ndata: {json.dumps({**event, 'sequence_number': number})}\n\n"
                       for number, event in enumerate(events)).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class Screen:
    """Small VT screen sufficient for OpenTUI's cursor-positioned render frames."""

    def __init__(self, width=160, height=50):
        self.width, self.height = width, height
        self.cells = [[" "] * width for _ in range(height)]
        self.x = self.y = 0
        self.pending = ""
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")

    def feed(self, data):
        self.pending += self.decoder.decode(data)
        while self.pending:
            if self.pending.startswith("\x1b["):
                match = re.match(r"\x1b\[([0-?]*)([ -/]*)([@-~])", self.pending)
                if not match:
                    return
                raw, _, command = match.groups()
                self.pending = self.pending[match.end():]
                if raw.startswith(("?", ">", "<", "=")):
                    continue
                values = [int(value) if value else 0 for value in raw.split(";")]
                n = values[0] or 1
                if command in ("H", "f"):
                    self.y, self.x = n - 1, (values[1] or 1) - 1 if len(values) > 1 else 0
                elif command == "A": self.y -= n
                elif command == "B": self.y += n
                elif command == "C": self.x += n
                elif command == "D": self.x -= n
                elif command == "G": self.x = n - 1
                elif command == "d": self.y = n - 1
                elif command == "J" and values[0] in (2, 3):
                    self.cells = [[" "] * self.width for _ in range(self.height)]
                elif command == "K" and 0 <= self.y < self.height:
                    start, end = (0, self.width) if values[0] == 2 else ((0, self.x + 1) if values[0] == 1 else (self.x, self.width))
                    for x in range(max(0, start), min(self.width, end)): self.cells[self.y][x] = " "
                continue
            if self.pending.startswith(("\x1b]", "\x1bP", "\x1b_")):
                match = re.search(r"\x07|\x1b\\", self.pending)
                if not match: return
                self.pending = self.pending[match.end():]
                continue
            if self.pending.startswith("\x1b"):
                if len(self.pending) < 2: return
                self.pending = self.pending[2:]
                continue
            char, self.pending = self.pending[0], self.pending[1:]
            if char == "\r": self.x = 0
            elif char == "\n": self.y += 1
            elif char == "\b": self.x = max(0, self.x - 1)
            elif char >= " ":
                if 0 <= self.y < self.height and 0 <= self.x < self.width: self.cells[self.y][self.x] = char
                self.x += 1

    def lines(self):
        return ["".join(row) for row in self.cells]

    def occurrences(self, text):
        return [(y, line.index(text)) for y, line in enumerate(self.lines()) if text in line]


def main():
    executable = shutil.which("opencode")
    plugin = Path(__file__).resolve().parents[1] / "plugins/codex-usage"
    with ThreadingHTTPServer(("127.0.0.1", 0), FixtureModel) as model, \
            tempfile.TemporaryDirectory(prefix="codex-usage-tui-", dir="/tmp/opencode") as directory:
        threading.Thread(target=model.serve_forever, daemon=True).start()
        root = Path(directory)
        for name in ("config/opencode", "data", "cache", "state", "runtime", "project"):
            (root / name).mkdir(parents=True, exist_ok=True)
        (root / "config/opencode/cli.json").write_text(json.dumps({
            "plugins": [str(plugin)], "animations": False, "highlights": False,
            "session": {"sidebar": "auto"}, "theme": {"name": "system"},
        }))
        (root / "config/opencode/opencode.json").write_text(json.dumps({
            "$schema": "https://opencode.ai/config.json", "model": "fixture/model",
            "providers": {"fixture": {"name": "Local layout fixture", "env": ["FIXTURE_API_KEY"],
                "package": "@opencode/ai/providers/openai/responses",
                "settings": {"baseURL": f"http://127.0.0.1:{model.server_port}/v1", "transport": "http", "encoding": "none"},
                "models": {"model": {"name": "Fixture", "limit": {"context": 1048576, "output": 1024}}}}},
        }))
        path = root / "usage.sock"
        listener = socket.socket(socket.AF_UNIX)
        listener.bind(str(path))
        listener.listen()
        listener.setblocking(False)
        peers = []
        actions = []
        fetched = datetime.now(timezone.utc)
        current = {}

        def snapshot(windows, refreshing=False):
            nonlocal current
            now = datetime.now(timezone.utc)
            current = {"version": 2, "status": "ok", "windows": windows,
                       "updatedAt": now.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                       "fetchedAt": fetched.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                       "attemptedAt": now.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                       "nextFetchAt": (now + timedelta(hours=1)).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                       "refreshing": refreshing, "mode": "hourly", "fastUntil": None}
            for peer in peers:
                peer.sendall((json.dumps(current) + "\n").encode())

        snapshot({"5h": 82, "7d": 41})
        environment = {"HOME": str(Path.home()), "PATH": os.environ["PATH"], "TERM": "xterm-256color",
                       "LANG": "C.UTF-8", "OPENCODE_CODEX_USAGE_SOCKET": str(path), "FIXTURE_API_KEY": "fake-local-only"}
        for name in ("CONFIG", "DATA", "CACHE", "STATE", "RUNTIME"):
            environment[f"XDG_{name}_HOME" if name != "RUNTIME" else "XDG_RUNTIME_DIR"] = str(root / name.lower())
        created = subprocess.run([executable, "api", "--standalone", "post", "/api/session", "--data",
                                  json.dumps({"title": "Quota sidebar smoke test", "location": {"directory": str(root / "project")}})],
                                 cwd=root / "project", env=environment, check=True, capture_output=True, timeout=25)
        response = json.loads(created.stdout)
        session_id = response.get("data", response)["id"]
        subprocess.run([executable, "run", "--standalone", "--auto", "--session", session_id,
                        "--title", "Quota sidebar smoke test", "--model", "fixture/model", "Local layout fixture"],
                       cwd=root / "project", env=environment, check=True, capture_output=True, timeout=25)
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 160, 0, 0))
        process = subprocess.Popen([executable, "--standalone", "--session", session_id],
                                   cwd=root / "project", env=environment, stdin=slave, stdout=slave,
                                   stderr=slave, start_new_session=True)
        os.close(slave)
        transcript = bytearray()
        screen = Screen()

        def expect(predicate, label, timeout=25):
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                if select.select([listener], [], [], 0)[0]:
                    peer, _ = listener.accept()
                    peer.settimeout(1)
                    actions.append(json.loads(peer.recv(1024)))
                    peers.append(peer)
                    peer.sendall((json.dumps(current) + "\n").encode())
                if select.select([master], [], [], 0.2)[0]:
                    try:
                        chunk = os.read(master, 65536)
                    except OSError:
                        break
                    transcript.extend(chunk)
                    if b"\x1b[6n" in chunk:
                        os.write(master, b"\x1b[1;1R")
                    screen.feed(chunk)
                if predicate(): return
                if process.poll() is not None:
                    break
            log = Path("/tmp/opencode/codex-usage-tui-smoke.log")
            log.write_bytes(transcript)
            log.with_suffix(".screen").write_text("\n".join(screen.lines()))
            raise AssertionError(f"TUI did not render {label}; isolated transcript: {log}")

        def footer_in_order(usage):
            return any(usage in line and "87.0K" in line and "commands" in line
                       and line.index(usage) < line.index("87.0K") < line.index("commands")
                       for line in screen.lines())

        def resize(width):
            nonlocal screen
            screen = Screen(width)
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 50, width, 0, 0))
            os.killpg(process.pid, signal.SIGWINCH)

        try:
            usage = "5h 82% · 7d 41%"
            header = f"Codex Usage ({(fetched + timedelta(hours=7)).strftime('%H:%M:%S')})"
            expect(lambda: len(screen.occurrences(usage)) == 2 and screen.occurrences(header)
                   and screen.occurrences("Context") and footer_in_order(usage),
                   "sidebar + HCM time and footer before context/commands")
            positions = screen.occurrences(usage)
            sidebar_y, sidebar_x = screen.occurrences(header)[0]
            context_y, context_x = screen.occurrences("Context")[0]
            assert sidebar_y < context_y and sidebar_x == context_x, {
                "Codex Usage": (sidebar_y, sidebar_x), "Context": (context_y, context_x)}
            footer_y, footer_x = max(positions)
            assert footer_y > sidebar_y and footer_x > 40 and footer_x < sidebar_x, positions
            snapshot({"5h": 82, "7d": 41}, refreshing=True)
            expect(lambda: any(char in "".join(screen.lines()) for char in "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"), "refresh spinner", 10)
            snapshot({"7d": 0})
            expect(lambda: len(screen.occurrences("7d 0%")) == 2 and not any(char in "".join(screen.lines()) for char in "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"), "weekly-only 0% and spinner stopped", 10)
            snapshot({"5h": 82, "7d": 41})
            expect(lambda: footer_in_order(usage), "two-window usage restored", 10)
            resize(110)
            expect(lambda: footer_in_order(usage), "footer visible at 110 columns", 10)
            resize(70)
            expect(lambda: footer_in_order(usage), "footer visible at 70 columns", 10)
            resize(69)
            expect(lambda: not screen.occurrences(usage)
                   and any("87.0K" in line and "commands" in line for line in screen.lines()),
                   "below 70 columns hides only plugin content", 10)
            resize(160)
            expect(lambda: len(screen.occurrences(usage)) == 2 and footer_in_order(usage), "footer restored after resize", 10)
            for peer in peers: peer.close()
            peers.clear()
            expect(lambda: len(screen.occurrences("Codex unavailable")) == 2, "disconnect hides old quota", 10)
            assert actions and all(action == {"action": "watch"} for action in actions), actions
            print("PASS: real TUI Codex sidebar above Context, HCM time, native spinner, weekly 0%, footer before context/commands, 69/70-column boundary, resize, passive watch, disconnect.")
        finally:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
            os.close(master)
            for peer in peers: peer.close()
            listener.close()
            model.shutdown()


if __name__ == "__main__":
    main()
