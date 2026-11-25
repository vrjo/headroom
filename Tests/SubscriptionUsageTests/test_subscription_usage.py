import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import subscription_usage as usage


class SubscriptionUsageTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.directory = self.home / "Library/Application Support/Headroom/Subscriptions"
        self.cache = self.directory / "usage.json"

    def fixture(self, relative, content):
        path = self.home / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(content), encoding="utf-8")
        return path

    def test_codex_rpc_and_model_specific_windows(self):
        source = """
import json, sys
assert sys.argv[1:] == ["app-server", "--listen", "stdio://"]
init = json.loads(input())
assert init["method"] == "initialize" and init["id"] == 1
print('{"method":"unrelated"}', flush=True)
print('{"id":1,"result":{}}', flush=True)
assert json.loads(input())["method"] == "initialized"
assert json.loads(input()) == {"id": 2, "method": "account/rateLimits/read"}
base = {"limitId":"codex","primary":{"usedPercent":24,"windowDurationMins":10080,"resetsAt":200}}
extra = {"limitName":"Spark","primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":100},
         "secondary":{"usedPercent":False,"windowDurationMins":10080}}
print(json.dumps({"id":2,"result":{"rateLimits":base,"rateLimitsByLimitId":{"codex":base,"spark":extra}}}),
      flush=True)
input()
"""
        path = self.home / "codex"
        path.write_text(f"#!{sys.executable}\n" + source, encoding="utf-8")
        path.chmod(0o700)
        env = dict(os.environ, PATH=str(self.home))
        started = int(time.time())
        at, windows = usage.collect_codex(env, self.home)
        self.assertGreaterEqual(at, started)
        self.assertEqual(windows, {"Weekly": (76, 200)})

    def test_gemini_structured_command_result_and_independent_resets(self):
        response = {"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
            {"name": "Gemini", "buckets": [
                {"name": "Quota", "window": "5h", "remaining_fraction": 0.725,
                 "reset_time": "2030-01-01T01:00:00+01:00"},
                {"name": "Quota", "window": "Weekly", "remaining_fraction": 0,
                 "reset_time": "2030-01-02T00:00:00Z"},
                {"name": "Disabled", "remaining_fraction": 0, "disabled": True},
                {"name": "Credits", "remaining_amount": 75},
            ]},
            {"name": "Gemini Flash", "buckets": [
                {"window": "5h", "remaining_fraction": 0.5},
            ]},
            {"name": "Claude and GPT", "buckets": [
                {"window": "5h", "remaining_fraction": 0},
            ]},
        ]}}}
        with patch.object(usage, "find_cli", return_value="/fake/agy"), patch.object(
                usage, "cli_output", side_effect=[b"1.5.12", json.dumps(response).encode()]) as run:
            _, windows = usage.collect_gemini({}, self.home)
        self.assertEqual(run.call_args.args[0], ["/fake/agy", "-p", "/usage", "--output-format",
                                                 "json", "--print-timeout", "15s"])
        self.assertEqual(windows, {"5h": (72.5, 1893456000), "Weekly": (0, 1893542400)})
        response.pop("command")
        self.assertEqual(usage.gemini_windows(response), {})

    def test_old_unsupported_agy_never_receives_a_prompt(self):
        with patch.object(usage, "find_cli", return_value="/fake/agy"), patch.object(
                usage, "cli_output", return_value=b"1.1.10") as run:
            self.assertIsNone(usage.collect_gemini({}, self.home))
        run.assert_called_once_with(["/fake/agy", "--version"], {}, self.home)

    def test_claude_reads_real_source_times_and_falls_back_to_desktop(self):
        now = int(time.time())
        solo = self.fixture(".claude/solo-daten/limit.json", {
            "version": 1, "zeit": now - 100,
            "fuenf_h": {"prozent": 12.5, "reset": now + 100},
            "woche": {"prozent": 43, "reset": now + 200},
        })
        self.fixture("Library/Application Support/Claude/plan-usage-history.json", {
            "version": 2, "samples": [{"t": (now - 200) * 1000, "u": {"fh": 10, "sd": 0}},
                                      {"t": (now + 60) * 1000, "u": {"fh": 70}}]
        })
        with patch.dict(os.environ, {"SOLO6_DATEN": str(solo.parent)}):
            self.assertEqual(usage.collect_claude(self.home), (
                now - 100, {"5h": (87.5, now + 100), "Weekly": (57, now + 200)}))
            solo.unlink()
            self.assertEqual(usage.collect_claude(self.home), (
                now - 200, {"5h": (90, None), "Weekly": (100, None)}))

    def test_claude_control_request_sends_no_user_turn(self):
        source = """
import json, sys
assert "--safe-mode" in sys.argv and "--no-session-persistence" in sys.argv
request, = map(json.loads, sys.stdin)
assert request == {"type":"control_request","request_id":"headroom-usage",
                   "request":{"subtype":"get_usage","skip_behaviors":True}}
print(json.dumps({"type":"control_response","response":{"request_id":"headroom-usage",
    "subtype":"success","response":{"rate_limits_available":True,"rate_limits":{
        "five_hour":{"utilization":31.5,"resets_at":1800000000},
        "seven_day":{"utilization":20,"resets_at":"2030-01-01T00:00:00Z"},
    }}}}))
"""
        path = self.home / "claude"
        path.write_text(f"#!{sys.executable}\n" + source, encoding="utf-8")
        path.chmod(0o700)
        env = dict(os.environ, PATH=str(self.home))
        with patch.object(usage, "collect_claude") as fallback:
            at, windows = usage.claude_subscription(self.home, env, self.home)
        self.assertGreater(at, 0)
        self.assertEqual(windows, {"5h": (68.5, 1800000000), "Weekly": (80, 1893456000)})
        fallback.assert_not_called()

    def test_failure_and_older_sample_leave_provider_unchanged(self):
        previous = usage.update_provider({}, (1234, {"5h": (73, 1400)}))
        for sample in (None, (2345, {}), (2345, {"5h": (None, None)}),
                       (1233, {"5h": (1, None)})):
            self.assertIs(usage.update_provider(previous, sample), previous)
        self.assertEqual(usage.update_provider(previous, (1234, {"5h": (73, 1400)})), previous)

    def test_history_is_bounded_and_only_reset_window_restarts(self):
        previous = {}
        for at in range(1, usage.HISTORY_LIMIT + 6):
            previous = usage.update_provider(previous, (at, {"5h": (40, 150), "Weekly": (60, 300)}))
        sample = (155, {"5h": (98, 200), "Weekly": (52, 300), "Other": (None, 400)})
        updated = usage.update_provider(previous, sample)
        five_hours, weekly, unknown = updated["windows"]
        self.assertEqual(five_hours["history"], [{"at": 155, "remaining": 98}])
        self.assertEqual(len(weekly["history"]), usage.HISTORY_LIMIT)
        self.assertEqual(weekly["history"][-1], {"at": 155, "remaining": 52})
        self.assertEqual(unknown["history"], [])

    def test_timeout_and_missing_cli_paths(self):
        with patch.object(usage, "TIMEOUT", 0.1):
            with self.assertRaises(subprocess.TimeoutExpired):
                usage.cli_output([sys.executable, "-c", "import time; time.sleep(60)"],
                                 os.environ, self.home)
        bin_dir = self.home / ".local/bin"
        bin_dir.mkdir(parents=True)
        binary = bin_dir / "agy"
        binary.touch()
        binary.chmod(0o700)
        with patch.dict(os.environ, {"PATH": "/usr/bin:/bin"}):
            self.assertEqual(usage.find_cli("agy", usage.gui_env(self.home)), str(binary))

    def test_lock_throttle_atomic_cache_and_provider_failure(self):
        with patch.object(usage, "collect_codex", return_value=(1100, {"5h": (80, 1400)})) as codex, (
                patch.object(usage, "claude_subscription", return_value=(900, {"Weekly": (66, None)}))), (
                patch.object(usage, "collect_gemini", side_effect=OSError)):
            usage.refresh(self.home)
            usage.refresh(self.home)
        codex.assert_called_once()
        original = self.cache.read_bytes()
        saved = json.loads(original)["providers"]
        self.assertEqual(saved["codex"]["sampledAt"], 1100)
        self.assertEqual(saved["claude"]["sampledAt"], 900)
        self.assertEqual(saved["gemini"], {"sampledAt": 0, "windows": []})
        self.assertEqual(self.cache.stat().st_mode & 0o777, 0o600)
        lock_path = self.directory / ".refresh.lock"
        expiry = time.time() - usage.THROTTLE - 1
        os.utime(lock_path, (expiry, expiry))
        with patch.object(usage, "collect_codex", side_effect=subprocess.TimeoutExpired([], 1)) as bad, (
                patch.object(usage, "claude_subscription", return_value=None)), (
                patch.object(usage, "collect_gemini", return_value=None)):
            with lock_path.open("rb") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                usage.refresh(self.home)
                bad.assert_not_called()
            usage.refresh(self.home)
            usage.refresh(self.home)
            bad.assert_called_once()
        self.assertEqual(self.cache.read_bytes(), original)
        self.assertEqual(list(self.directory.glob("*.tmp")), [])

    def test_failed_atomic_write_keeps_previous_json(self):
        self.directory.mkdir(parents=True)
        self.cache.write_text("{}\n", encoding="utf-8")
        with patch.object(usage.os, "replace", side_effect=OSError):
            with self.assertRaises(OSError):
                usage.atomic_write(self.cache, {"providers": {}})
        self.assertEqual(self.cache.read_text(encoding="utf-8"), "{}\n")
        self.assertEqual(list(self.directory.glob("*.tmp")), [])


if __name__ == "__main__":
    unittest.main()
