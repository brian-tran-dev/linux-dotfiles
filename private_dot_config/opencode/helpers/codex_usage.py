"""Private host-only Codex usage server. Credentials never leave the host."""

import argparse
import asyncio
import contextlib
from datetime import datetime, timezone
import fcntl
import json
import math
import os
from pathlib import Path
import shutil
import signal
import socket
import stat
import struct
import subprocess
import tempfile
import time


HOURLY = 60 * 60
FAST = 2 * 60
LEASE = 15 * 60
FETCH_TIMEOUT = 30
RETRY_DELAYS = (0.15, 0.3, 0.55)


def utc(timestamp=None):
    return datetime.fromtimestamp(time.time() if timestamp is None else timestamp, timezone.utc).isoformat(
        timespec="milliseconds").replace("+00:00", "Z")


def codex_home():
    data = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
    return Path(os.environ.get("OPENCODE_CODEX_HOME", data / "opencode-codex"))


def cache_path():
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    return runtime / "opencode-codex-usage/status.json"


def socket_path():
    return cache_path().with_name("usage.sock")


def codex_command():
    executable = os.environ.get("OPENCODE_CODEX_BIN") or shutil.which("codex")
    if not executable:
        # systemd's PATH doesn't include Fish's NVM installation.
        candidates = list((Path.home() / ".local/share/nvm").glob("v*/bin/codex"))
        candidates += list((Path.home() / ".nvm/versions/node").glob("v*/bin/codex"))
        candidates = [path for path in candidates if os.access(path, os.X_OK)]
        if not candidates:
            raise OSError("Codex CLI is not installed")
        executable = str(max(candidates, key=lambda path: path.stat().st_mtime))
    environment = dict(os.environ, CODEX_HOME=str(codex_home()))
    environment["PATH"] = str(Path(executable).parent) + os.pathsep + os.environ.get("PATH", os.defpath)
    return [executable, "-c", 'cli_auth_credentials_store="file"'], environment


def remaining_windows(result):
    buckets = result.get("rateLimitsByLimitId")
    limits = buckets.get("codex") if isinstance(buckets, dict) and "codex" in buckets else result.get("rateLimits")
    if not isinstance(limits, dict) or limits.get("limitId") not in (None, "codex"):
        raise ValueError("Codex quota is unavailable")
    windows = {}
    for label, duration in (("5h", 300), ("7d", 10080)):
        for window in (limits.get("primary"), limits.get("secondary")):
            if not isinstance(window, dict) or window.get("windowDurationMins") != duration:
                continue
            used = window.get("usedPercent")
            if type(used) not in (int, float) or not math.isfinite(used) or not 0 <= used <= 100:
                raise ValueError("Invalid quota percentage")
            windows[label] = math.floor(100 - used + 0.5)
            break
    if not windows:
        raise ValueError("No recognized quota windows")
    return windows


async def read_limits(command, environment):
    process = await asyncio.create_subprocess_exec(
        *command, "app-server", "--listen", "stdio://",
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL, env=environment,
        cwd=environment["CODEX_HOME"], limit=1024 * 1024,
    )

    async def send(message):
        process.stdin.write((json.dumps(message) + "\n").encode())
        await process.stdin.drain()

    async def response(identifier):
        while True:
            line = await process.stdout.readline()
            if not line:
                raise OSError("Codex exited before responding")
            message = json.loads(line)
            if message.get("id") != identifier:
                continue
            if "error" in message:
                # Do not copy upstream error messages or account details into logs.
                raise ValueError("Codex request failed")
            return message["result"]

    try:
        await send({"id": 1, "method": "initialize", "params": {
            "clientInfo": {"name": "opencode_usage_monitor", "title": "OpenCode usage monitor", "version": "1.0.0"},
        }})
        await response(1)
        await send({"method": "initialized", "params": {}})
        await send({"id": 2, "method": "account/rateLimits/read", "params": {}})
        return await response(2)
    finally:
        if process.returncode is None:
            try:
                process.terminate()
            except ProcessLookupError:
                pass
        try:
            await asyncio.wait_for(process.wait(), timeout=2)
        except asyncio.TimeoutError:
            process.kill()
            await process.wait()


def write_snapshot(path, snapshot):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=".status-", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w") as output:
            json.dump(snapshot, output, allow_nan=False)
            output.write("\n")
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


async def fetch_usage():
    home = codex_home()
    home.mkdir(mode=0o700, parents=True, exist_ok=True)
    if not (home / "auth.json").is_file():
        raise ValueError("Dedicated login required")
    command, environment = codex_command()

    async def read_with_retries():
        for attempt in range(len(RETRY_DELAYS) + 1):
            try:
                result = await read_limits(command, environment)
                return remaining_windows(result)
            except Exception:
                if attempt == len(RETRY_DELAYS):
                    raise
                await asyncio.sleep(RETRY_DELAYS[attempt])

    # Requests and backoffs share one budget; cancellation stops the whole cycle.
    return await asyncio.wait_for(read_with_retries(), timeout=FETCH_TIMEOUT)


class Schedule:
    """Use a monotonic clock for deadlines; UTC is only for display/storage."""

    def __init__(self):
        self.fast_until = 0
        self.last_attempt = None
        self.immediate = True

    def fast(self, now):
        return now < self.fast_until

    def activate(self, now, refreshing=False):
        transition = not self.fast(now)
        self.fast_until = now + LEASE
        if transition and not refreshing:
            self.immediate = True
        return transition

    def due_at(self, now):
        if self.immediate or self.last_attempt is None:
            return now
        return self.last_attempt + (FAST if self.fast(now) else HOURLY)

    def start(self, now):
        self.immediate = False
        self.last_attempt = now


class UsageServer:
    def __init__(self, path=None, fetch=fetch_usage):
        self.path = path or cache_path()
        self.fetch = fetch
        self.schedule = Schedule()
        self.wakeup = asyncio.Event()
        self.watchers = set()
        self.refreshing = False
        self.windows = {}
        self.fetched_at = None
        self.attempted_at = None
        self.status = "unavailable"

    def snapshot(self):
        now, wall = time.monotonic(), time.time()
        return {
            "version": 2, "updatedAt": utc(wall), "fetchedAt": self.fetched_at,
            "attemptedAt": self.attempted_at, "refreshing": self.refreshing,
            "status": self.status, "windows": self.windows,
            "mode": "fast" if self.schedule.fast(now) else "hourly",
            "fastUntil": utc(wall + self.schedule.fast_until - now) if self.schedule.fast(now) else None,
            "nextFetchAt": utc(wall + max(0, self.schedule.due_at(now) - now)),
        }

    def publish(self):
        snapshot = self.snapshot()
        write_snapshot(self.path, snapshot)
        message = (json.dumps(snapshot) + "\n").encode()
        for writer in tuple(self.watchers):
            if writer.is_closing() or writer.transport.get_write_buffer_size() > 65536:
                self.watchers.discard(writer)
                writer.close()
            else:
                writer.write(message)

    def activate(self):
        self.schedule.activate(time.monotonic(), self.refreshing)
        self.publish()
        self.wakeup.set()

    async def worker(self):
        previous_mode = None
        while True:
            self.wakeup.clear()
            now = time.monotonic()
            mode = self.schedule.fast(now)
            if now >= self.schedule.due_at(now):
                self.schedule.start(now)
                self.refreshing = True
                self.attempted_at = utc()
                self.publish()
                try:
                    self.windows = await self.fetch()
                    self.fetched_at = utc()
                    self.status = "ok"
                except Exception:
                    # Never log upstream bodies, tokens, prompts, or account data.
                    self.status = "unavailable"
                finally:
                    self.refreshing = False
                    self.publish()
                print(f"{utc()} Codex usage fetch: {self.status}", flush=True)
                previous_mode = mode
                continue
            if mode != previous_mode:
                self.publish()
                previous_mode = mode
            deadline = self.schedule.due_at(now)
            if mode:
                deadline = min(deadline, self.schedule.fast_until)
            try:
                await asyncio.wait_for(self.wakeup.wait(), timeout=max(0, deadline - now))
            except asyncio.TimeoutError:
                pass

    async def handle(self, reader, writer):
        try:
            peer = writer.get_extra_info("socket")
            _, uid, _ = struct.unpack("3i", peer.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            if uid != os.getuid():
                return
            raw = await asyncio.wait_for(reader.readline(), timeout=3)
            request = json.loads(raw)
            if not raw.endswith(b"\n") or len(raw) > 1024 or not isinstance(request, dict) or set(request) != {"action"}:
                raise ValueError("Invalid request")
            action = request["action"]
            if action not in ("activate", "status", "watch"):
                raise ValueError("Invalid action")
            if action == "activate":
                self.activate()
            writer.write((json.dumps(self.snapshot()) + "\n").encode())
            if action == "watch":
                # Register before yielding so a refresh cannot race the initial state.
                self.watchers.add(writer)
            await asyncio.wait_for(writer.drain(), timeout=2)
            if action == "watch":
                # A subscription only reads state; it never renews the fast lease.
                await reader.read(1)
        except (OSError, ValueError, asyncio.TimeoutError):
            pass
        finally:
            self.watchers.discard(writer)
            writer.close()
            with contextlib.suppress(OSError):
                await writer.wait_closed()

    async def serve(self):
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        path = self.path.with_name("usage.sock")
        # Guard against a second manually launched server unlinking our socket.
        with (self.path.parent / "server.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if path.exists():
                if not stat.S_ISSOCK(path.lstat().st_mode):
                    raise ValueError("Usage socket path is not a socket")
                path.unlink()
            self.publish()
            server = await asyncio.start_unix_server(self.handle, path=path, limit=1024)
            os.chmod(path, 0o600)
            stop = asyncio.Event()
            loop = asyncio.get_running_loop()
            for sig in (signal.SIGINT, signal.SIGTERM):
                loop.add_signal_handler(sig, stop.set)
            worker = asyncio.create_task(self.worker())
            try:
                async with server:
                    stopping = asyncio.create_task(stop.wait())
                    await asyncio.wait((worker, stopping), return_when=asyncio.FIRST_COMPLETED)
                    if worker.done():
                        await worker
            finally:
                worker.cancel()
                stopping.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await worker
                self.status, self.refreshing = "unavailable", False
                self.publish()
                for writer in tuple(self.watchers):
                    writer.close()
                path.unlink(missing_ok=True)


async def exchange(action):
    reader, writer = await asyncio.open_unix_connection(socket_path(), limit=4096)
    try:
        writer.write((json.dumps({"action": action}) + "\n").encode())
        await writer.drain()
        return json.loads(await asyncio.wait_for(reader.readline(), timeout=3))
    finally:
        writer.close()
        await writer.wait_closed()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("serve", "activate", "status", "login"))
    parser.add_argument("--device-auth", action="store_true", help="Use device-code login instead of a browser callback")
    arguments = parser.parse_args()
    os.umask(0o077)
    if arguments.action == "serve":
        asyncio.run(UsageServer().serve())
        return 0
    if arguments.action in ("activate", "status"):
        print(json.dumps(asyncio.run(exchange(arguments.action)), indent=2))
        return 0
    codex_home().mkdir(mode=0o700, parents=True, exist_ok=True)
    command, environment = codex_command()
    result = subprocess.run(command + ["login"] + (["--device-auth"] if arguments.device_auth else []),
                            env=environment, cwd=codex_home())
    if result.returncode:
        return result.returncode
    result = subprocess.run(["systemctl", "--user", "start", "opencode-codex-usage.service"])
    if result.returncode:
        return result.returncode
    # Wait for the socket after a newly started Type=simple service.
    for _ in range(30):
        try:
            asyncio.run(exchange("activate"))
            return 0
        except OSError:
            time.sleep(0.1)
    print("Login saved; usage service is not available yet.")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
