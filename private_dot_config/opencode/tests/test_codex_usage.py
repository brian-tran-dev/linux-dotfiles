import asyncio
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import socket
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import AsyncMock, call, patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("codex_usage", ROOT / "helpers/codex_usage.py")
usage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(usage)


def window(minutes, used):
    return {"windowDurationMins": minutes, "usedPercent": used}


class CollectorTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)

    def test_remaining_windows_and_rounding(self):
        result = {"rateLimits": {"primary": window(10080, 59), "secondary": window(300, 18)}}
        self.assertEqual(usage.remaining_windows(result), {"5h": 82, "7d": 41})
        self.assertEqual(usage.remaining_windows({"rateLimits": {"primary": window(10080, 100)}}), {"7d": 0})
        self.assertEqual(usage.remaining_windows({"rateLimits": {"primary": window(10080, 0)}}), {"7d": 100})
        self.assertEqual(usage.remaining_windows({"rateLimits": {"secondary": window(300, 18.5)}}), {"5h": 82})

    def test_codex_bucket_is_preferred_over_other_models(self):
        result = {"rateLimits": {"primary": window(10080, 99)}, "rateLimitsByLimitId": {
            "codex": {"primary": window(10080, 1)},
            "codex_other": {"primary": window(10080, 80)},
        }}
        self.assertEqual(usage.remaining_windows(result), {"7d": 99})
        with self.assertRaises(ValueError):
            usage.remaining_windows({"rateLimits": {"limitId": "codex_other", "primary": window(10080, 80)}})

    def test_invalid_windows_are_not_reported_as_current_quota(self):
        for value in ({}, {"rateLimits": None}, {"rateLimits": {}},
                      {"rateLimits": {"primary": window(60, 20)}}):
            with self.subTest(value=value), self.assertRaises(ValueError):
                usage.remaining_windows(value)
        for used in (-1, 101, float("nan"), float("inf"), "20", None, True):
            with self.subTest(used=used), self.assertRaises(ValueError):
                usage.remaining_windows({"rateLimits": {"primary": window(300, used)}})

    def test_snapshot_is_atomic_private_and_contains_no_upstream_fields(self):
        path = self.root / "cache/status.json"
        server = usage.UsageServer(path)
        server.windows, server.status = {"7d": 99}, "ok"
        server.fetched_at = usage.utc()
        server.publish()
        old_inode = path.stat().st_ino
        server.windows = {"7d": 0}
        server.publish()
        snapshot = json.loads(path.read_text())
        self.assertNotEqual(path.stat().st_ino, old_inode)
        self.assertEqual(set(snapshot), {"version", "status", "updatedAt", "windows", "fetchedAt",
                                         "attemptedAt", "refreshing", "mode", "fastUntil", "nextFetchAt"})
        self.assertEqual(snapshot["windows"], {"7d": 0})
        self.assertEqual(snapshot["status"], "ok")
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(path.parent.stat().st_mode), 0o700)
        self.assertEqual(list(path.parent.iterdir()), [path])

    def test_missing_dedicated_login_never_uses_normal_codex_home(self):
        with patch.object(usage, "codex_home", return_value=self.root / "dedicated"), \
                patch.object(usage, "codex_command") as command, self.assertRaises(ValueError):
            asyncio.run(usage.fetch_usage())
        command.assert_not_called()

    def test_command_isolates_credentials_and_supports_npm_node_wrapper(self):
        executable = "/example/nvm/bin/codex"
        with patch.dict(os.environ, {"OPENCODE_CODEX_BIN": executable, "CODEX_HOME": "/wrong/home"}), \
                patch.object(usage, "codex_home", return_value=self.root):
            command, environment = usage.codex_command()
        self.assertEqual(command, [executable, "-c", 'cli_auth_credentials_store="file"'])
        self.assertEqual(environment["CODEX_HOME"], str(self.root))
        self.assertTrue(environment["PATH"].startswith("/example/nvm/bin:"))

    def run_fake_codex(self, program, timeout=3):
        return asyncio.run(asyncio.wait_for(usage.read_limits(
            [sys.executable, "-c", program], dict(os.environ, CODEX_HOME=str(self.root)),
        ), timeout=timeout))

    def test_rpc_handshake_and_quota_read_do_not_start_inference(self):
        program = '''
import json, sys
message = json.loads(sys.stdin.readline())
assert message["method"] == "initialize"
print(json.dumps({"id": message["id"], "result": {}}), flush=True)
assert json.loads(sys.stdin.readline())["method"] == "initialized"
message = json.loads(sys.stdin.readline())
assert message["method"] == "account/rateLimits/read"
print(json.dumps({"method": "account/updated", "params": {"email": "private"}}), flush=True)
print(json.dumps({"id": message["id"], "result": {"rateLimits": {"primary": {"windowDurationMins": 10080, "usedPercent": 1}}}}), flush=True)
sys.stdin.read()
'''
        self.assertEqual(usage.remaining_windows(self.run_fake_codex(program)), {"7d": 99})

    def test_rpc_errors_do_not_include_upstream_messages(self):
        program = '''
import json, sys
message = json.loads(sys.stdin.readline())
print(json.dumps({"id": message["id"], "error": {"message": "secret token"}}), flush=True)
sys.stdin.read()
'''
        with self.assertRaisesRegex(ValueError, "^Codex request failed$"):
            self.run_fake_codex(program)

    def test_successful_collection_publishes_only_normalized_quota(self):
        home = self.root / "dedicated"
        home.mkdir()
        (home / "auth.json").write_text("test placeholder; the collector must not parse this")
        executable = self.root / "codex"
        executable.write_text(f'''#!{sys.executable}
import json, sys
for line in sys.stdin:
    message = json.loads(line)
    if message.get("method") == "initialize":
        print(json.dumps({{"id": message["id"], "result": {{}}}}), flush=True)
    elif message.get("method") == "account/rateLimits/read":
        print(json.dumps({{"id": message["id"], "result": {{"private": "do not publish", "rateLimits": {{"primary": {{"windowDurationMins": 10080, "usedPercent": 1}}}}}}}}), flush=True)
''')
        executable.chmod(0o700)
        with patch.dict(os.environ, {"OPENCODE_CODEX_BIN": str(executable)}), \
                patch.object(usage, "codex_home", return_value=home):
            windows = asyncio.run(usage.fetch_usage())
        self.assertEqual(windows, {"7d": 99})
        self.assertNotIn("private", json.dumps(windows))
        self.assertNotIn("placeholder", json.dumps(windows))

    def test_rpc_timeout_reaps_the_child(self):
        pidfile = self.root / "pid"
        program = f"import os, pathlib, time; pathlib.Path({str(pidfile)!r}).write_text(str(os.getpid())); time.sleep(20)"
        with self.assertRaises(asyncio.TimeoutError):
            self.run_fake_codex(program, timeout=0.3)
        with self.assertRaises(ProcessLookupError):
            os.kill(int(pidfile.read_text()), 0)


class FetchRetryTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / "auth.json").write_text("test placeholder")
        self.enterContext(patch.object(usage, "codex_home", return_value=self.root))
        self.enterContext(patch.object(usage, "codex_command", return_value=(["fake-codex"], {})))
        self.read = self.enterContext(patch.object(usage, "read_limits", new_callable=AsyncMock))
        self.quota = {"rateLimits": {"primary": window(10080, 1)}}
        self.read.return_value = self.quota

    async def test_success_does_not_retry_or_delay(self):
        with patch.object(usage.asyncio, "sleep", new_callable=AsyncMock) as sleep:
            self.assertEqual(await usage.fetch_usage(), {"7d": 99})
        self.read.assert_awaited_once()
        sleep.assert_not_awaited()

    async def test_transient_failures_retry_after_requested_delays_and_stop_on_success(self):
        for failures in range(1, 4):
            with self.subTest(failures=failures):
                self.read.reset_mock()
                self.read.side_effect = [OSError("temporary request failure")] * failures + [self.quota]
                with patch.object(usage.asyncio, "sleep", new_callable=AsyncMock) as sleep:
                    self.assertEqual(await usage.fetch_usage(), {"7d": 99})
                self.assertEqual(self.read.await_count, failures + 1)
                self.assertEqual(sleep.await_args_list, [call(delay) for delay in (0.15, 0.3, 0.55)[:failures]])

    async def test_exhausted_retries_raise_the_last_error(self):
        for error in (OSError("request failed"), ValueError("Codex request failed"), asyncio.TimeoutError()):
            with self.subTest(error=type(error).__name__):
                self.read.reset_mock()
                self.read.side_effect = error
                with patch.object(usage.asyncio, "sleep", new_callable=AsyncMock) as sleep:
                    with self.assertRaises(type(error)) as failure:
                        await usage.fetch_usage()
                self.assertIs(failure.exception, error)
                self.assertEqual(self.read.await_count, 4)
                self.assertEqual(sleep.await_args_list, [call(0.15), call(0.3), call(0.55)])

    async def test_invalid_quota_is_retried_before_becoming_unavailable(self):
        self.read.side_effect = [{}, self.quota]
        with patch.object(usage.asyncio, "sleep", new_callable=AsyncMock) as sleep:
            self.assertEqual(await usage.fetch_usage(), {"7d": 99})
        self.assertEqual(self.read.await_count, 2)
        sleep.assert_awaited_once_with(0.15)

    async def test_retry_delays_share_the_overall_timeout(self):
        self.read.side_effect = OSError("temporary request failure")
        with patch.object(usage, "FETCH_TIMEOUT", 0.02):
            with self.assertRaises(asyncio.TimeoutError):
                await usage.fetch_usage()
        self.read.assert_awaited_once()

    async def test_overall_timeout_cancels_an_in_flight_request_without_retrying(self):
        cancelled = asyncio.Event()

        async def pending(*arguments):
            try:
                await asyncio.Event().wait()
            finally:
                cancelled.set()

        self.read.side_effect = pending
        with patch.object(usage, "FETCH_TIMEOUT", 0.02), \
                patch.object(usage.asyncio, "sleep", new_callable=AsyncMock) as sleep:
            with self.assertRaises(asyncio.TimeoutError):
                await usage.fetch_usage()
        self.assertTrue(cancelled.is_set())
        self.read.assert_awaited_once()
        sleep.assert_not_awaited()

    async def test_cancellation_during_backoff_stops_retries(self):
        sleeping = asyncio.Event()

        async def backoff(delay):
            sleeping.set()
            await asyncio.Event().wait()

        self.read.side_effect = OSError("temporary request failure")
        with patch.object(usage.asyncio, "sleep", side_effect=backoff) as sleep:
            task = asyncio.create_task(usage.fetch_usage())
            try:
                await asyncio.wait_for(sleeping.wait(), timeout=1)
                task.cancel()
                with self.assertRaises(asyncio.CancelledError):
                    await task
            finally:
                task.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await task
        self.read.assert_awaited_once()
        sleep.assert_awaited_once_with(0.15)


class LauncherTest(unittest.TestCase):
    def test_container_only_receives_read_only_cache_not_credentials(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
            root = Path(directory)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            runtime = root / "runtime"
            cache = runtime / "opencode-codex-usage"
            cache.mkdir(parents=True)
            project = root / "project"
            project.mkdir()
            log = root / "podman.json"
            for name, source in {
                "systemctl": "#!/bin/sh\nexit 0\n",
                "podman": f'#!{sys.executable}\nimport json, sys\nfrom pathlib import Path\nif sys.argv[1:3] != ["image", "exists"]: Path({str(log)!r}).write_text(json.dumps(sys.argv[1:]))\n',
            }.items():
                path = bin_dir / name
                path.write_text(source)
                path.chmod(0o700)
            with contextlib.ExitStack() as stack:
                for name in ("opencode-notify/notify.sock", "opencode-clipboard/clipboard.sock"):
                    path = runtime / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    connection = stack.enter_context(socket.socket(socket.AF_UNIX))
                    connection.bind(str(path))
                environment = dict(os.environ, XDG_RUNTIME_DIR=str(runtime), HERDR_ENV="0",
                                   PATH=str(bin_dir) + os.pathsep + os.environ["PATH"])
                for workdir in (project, cache):
                    subprocess.run(["fish", "-c", 'source "$argv[1]"; chat "$argv[2]"', "--",
                                    str(Path.home() / ".config/fish/functions/chat.fish"), str(workdir)],
                                   env=environment, check=True, capture_output=True, timeout=10)
                    arguments = json.loads(log.read_text())
                    mounts = [arguments[i + 1] for i, arg in enumerate(arguments) if arg == "--mount"]
                    self.assertIn(f"type=bind,src={cache},dst={cache},ro", mounts)
                    self.assertNotIn(f"type=bind,src={cache},dst={cache}", mounts)
                    self.assertIn(f"OPENCODE_CODEX_USAGE_FILE={cache}/status.json", arguments)
                    self.assertIn(f"OPENCODE_CODEX_USAGE_SOCKET={cache}/usage.sock", arguments)
                    self.assertFalse(any("/.codex" in mount or "/opencode-codex," in mount for mount in mounts))


class ScheduleTest(unittest.TestCase):
    def test_default_is_hourly_and_startup_fetch_is_immediate(self):
        schedule = usage.Schedule()
        self.assertFalse(schedule.fast(0))
        self.assertEqual(schedule.due_at(0), 0)
        schedule.start(10)
        self.assertEqual(schedule.due_at(20), 3610)

    def test_hourly_to_fast_fetches_immediately(self):
        schedule = usage.Schedule()
        schedule.start(0)
        self.assertTrue(schedule.activate(60))
        self.assertEqual(schedule.fast_until, 960)
        self.assertEqual(schedule.due_at(60), 60)
        schedule.start(60)
        self.assertEqual(schedule.due_at(61), 180)

    def test_repeated_activation_extends_lease_without_resetting_cadence(self):
        schedule = usage.Schedule()
        schedule.activate(0)
        schedule.start(240)
        self.assertFalse(schedule.activate(300))
        self.assertEqual(schedule.fast_until, 1200)
        self.assertEqual(schedule.due_at(300), 360)

    def test_expiry_returns_to_hourly_without_an_extra_fetch(self):
        schedule = usage.Schedule()
        schedule.activate(0)
        schedule.start(840)
        self.assertFalse(schedule.fast(900))
        self.assertEqual(schedule.due_at(900), 4440)

    def test_activation_coalesces_with_an_in_progress_fetch(self):
        schedule = usage.Schedule()
        schedule.start(0)
        schedule.activate(5, refreshing=True)
        self.assertFalse(schedule.immediate)
        self.assertEqual(schedule.due_at(5), 120)


class ServerTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.directory = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.root = Path(self.directory.name)
        self.calls = 0
        self.hold = asyncio.Event()
        self.hold.set()
        self.failure = False

        async def fetch():
            self.calls += 1
            await self.hold.wait()
            if self.failure:
                raise ValueError("private upstream error")
            return {"7d": 99}

        self.service = usage.UsageServer(self.root / "status.json", fetch)
        self.server = await asyncio.start_unix_server(self.service.handle, path=self.root / "usage.sock", limit=1024)
        self.output = io.StringIO()
        self.redirect = contextlib.redirect_stdout(self.output)
        self.redirect.__enter__()
        self.worker = asyncio.create_task(self.service.worker())
        await self.wait_until(lambda: self.service.status == "ok")

    async def asyncTearDown(self):
        self.worker.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await self.worker
        for writer in tuple(self.service.watchers):
            writer.close()
        self.server.close()
        await self.server.wait_closed()
        await asyncio.sleep(0)
        self.redirect.__exit__(None, None, None)
        self.directory.cleanup()

    async def wait_until(self, predicate):
        deadline = time.monotonic() + 2
        while not predicate():
            if time.monotonic() > deadline:
                raise AssertionError("Usage server did not reach expected state")
            await asyncio.sleep(0.005)

    async def exchange(self, request):
        reader, writer = await asyncio.open_unix_connection(self.root / "usage.sock")
        try:
            writer.write((json.dumps(request) + "\n").encode())
            await writer.drain()
            result = await asyncio.wait_for(reader.readline(), timeout=2)
            return json.loads(result) if result else None
        except ConnectionResetError:
            return None
        finally:
            writer.close()
            with contextlib.suppress(ConnectionResetError):
                await writer.wait_closed()

    async def test_status_and_watch_are_passive_and_timestamps_are_utc(self):
        snapshot = await self.exchange({"action": "status"})
        self.assertEqual(snapshot["mode"], "hourly")
        self.assertEqual(snapshot["windows"], {"7d": 99})
        for field in ("fetchedAt", "attemptedAt", "updatedAt", "nextFetchAt"):
            self.assertRegex(snapshot[field], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$")
        await self.exchange({"action": "watch"})
        self.assertEqual(self.service.schedule.fast_until, 0)
        self.assertEqual(self.calls, 1)

    async def test_activation_fetches_once_and_notifies_watchers_of_spinner_state(self):
        reader, writer = await asyncio.open_unix_connection(self.root / "usage.sock")
        writer.write(b'{"action":"watch"}\n')
        await writer.drain()
        first = json.loads(await reader.readline())
        self.hold.clear()
        await self.exchange({"action": "activate"})
        await self.wait_until(lambda: self.service.refreshing)
        while True:
            snapshot = json.loads(await asyncio.wait_for(reader.readline(), timeout=2))
            if snapshot["refreshing"]:
                break
        self.assertEqual(snapshot["fetchedAt"], first["fetchedAt"])
        self.assertEqual(snapshot["windows"], first["windows"])
        old_deadline = self.service.schedule.fast_until
        await self.exchange({"action": "activate"})
        self.assertGreater(self.service.schedule.fast_until, old_deadline)
        self.assertEqual(self.calls, 2)
        self.hold.set()
        await self.wait_until(lambda: not self.service.refreshing)
        self.assertEqual(self.calls, 2)
        writer.close()
        await writer.wait_closed()

    async def test_failure_keeps_last_success_time_but_does_not_claim_current_usage(self):
        fetched_at = self.service.fetched_at
        self.failure = True
        await self.exchange({"action": "activate"})
        await self.wait_until(lambda: self.service.status == "unavailable" and not self.service.refreshing)
        self.assertEqual(self.service.fetched_at, fetched_at)
        self.assertEqual(self.service.windows, {"7d": 99})
        self.assertNotIn("private upstream error", self.output.getvalue())
        self.assertFalse(json.loads((self.root / "status.json").read_text())["refreshing"])

    async def test_retries_remain_one_refresh_without_publishing_intermediate_failure(self):
        (self.root / "auth.json").write_text("test placeholder")
        fetched_at = self.service.fetched_at
        snapshots = []
        attempts = []

        async def read(*arguments):
            snapshots.append(self.service.snapshot())
            attempts.append(self.service.schedule.last_attempt)
            if len(snapshots) < 4:
                raise ValueError("Codex request failed")
            return {"rateLimits": {"primary": window(10080, 18)}}

        self.service.fetch = usage.fetch_usage
        with patch.object(usage, "codex_home", return_value=self.root), \
                patch.object(usage, "codex_command", return_value=(["fake-codex"], {})), \
                patch.object(usage, "read_limits", side_effect=read):
            await self.exchange({"action": "activate"})
            await self.wait_until(lambda: len(snapshots) == 4 and not self.service.refreshing)
        for snapshot in snapshots:
            self.assertTrue(snapshot["refreshing"])
            self.assertEqual(snapshot["status"], "ok")
            self.assertEqual(snapshot["fetchedAt"], fetched_at)
            self.assertEqual(snapshot["windows"], {"7d": 99})
        self.assertEqual(len(set(attempts)), 1)
        self.assertEqual(self.service.status, "ok")
        self.assertEqual(self.service.windows, {"7d": 82})
        self.assertNotEqual(self.service.fetched_at, fetched_at)
        self.assertNotIn("unavailable", self.output.getvalue())

    async def test_socket_rejects_arbitrary_commands_and_client_selected_intervals(self):
        for request in ({"action": "exec", "command": "sh"}, {"action": "activate", "seconds": 1},
                        {"action": "refresh"}, [], {"action": "x" * 2000}):
            self.assertIsNone(await self.exchange(request))
        self.assertEqual(self.service.schedule.fast_until, 0)

    async def test_socket_rejects_a_different_host_uid(self):
        uid = os.getuid()
        with patch.object(usage.os, "getuid", return_value=uid + 1):
            self.assertIsNone(await self.exchange({"action": "activate"}))
        self.assertEqual(self.service.schedule.fast_until, 0)


if __name__ == "__main__":
    unittest.main()
