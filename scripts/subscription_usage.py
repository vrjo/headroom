#!/usr/bin/env python3
"""Refresh Headroom's shared subscription cache once, on demand."""

import datetime
import fcntl
import json
import os
from pathlib import Path
import re
import select
import shutil
import signal
import subprocess
import tempfile
import time
from contextlib import contextmanager


THROTTLE = 120
TIMEOUT = 18
HISTORY_LIMIT = 128
MAX_BYTES = 1024 * 1024
PROVIDERS = ("codex", "claude", "gemini")
CLAUDE_WINDOWS = (("5h", "fuenf_h", "fh"), ("Weekly", "woche", "sd"))


def obj(value):
    return value if isinstance(value, dict) else {}


def items(value):
    return value if isinstance(value, list) else []


def percent(value):
    if type(value) in (int, float) and 0 <= value <= 100:
        return value
    return None


def timestamp(value):
    if isinstance(value, str):
        try:
            date = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
            value = date.timestamp() if date.tzinfo is not None else None
        except (ValueError, OverflowError, OSError):
            return None
    if type(value) in (int, float) and 0 < value < 10**12:
        return int(value) or None
    return None


def as_remaining(used):
    used = percent(used)
    return round(100 - used, 8) if used is not None else None


def label(value):
    if isinstance(value, str) and 0 < len(value) <= 120 and value.isprintable():
        return value.strip()
    return ""


def read_json(path):
    try:
        with path.open("rb") as source:
            data = source.read(MAX_BYTES + 1)
        if len(data) <= MAX_BYTES:
            return obj(json.loads(data))
    except (OSError, ValueError, RecursionError):
        pass
    return {}


def gui_env(home):
    paths = (home / ".local/bin", home / ".npm-global/bin", home / ".volta/bin",
             "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
             "/usr/sbin", "/sbin")
    env = os.environ.copy()
    path = env.get("PATH", "").split(os.pathsep)
    env["PATH"] = os.pathsep.join(dict.fromkeys(
        [entry for entry in path if os.path.isabs(entry)] + list(map(str, paths))))
    return env


def find_cli(name, env):
    path = shutil.which(name, path=env["PATH"])
    if path or name != "codex":
        return path
    for app_dir in (Path("/Applications"), Path.home() / "Applications"):
        resources = app_dir / "ChatGPT.app/Contents/Resources"
        for candidate in (resources / "codex",
                          resources / "codex-cli/CodexCLI.app/Contents/MacOS/codex"):
            if candidate.is_file() and os.access(candidate, os.X_OK):
                return str(candidate)
    return None


@contextmanager
def command(args, env, cwd, interactive=False):
    deadline = time.monotonic() + TIMEOUT
    proc = subprocess.Popen(args, env=env, cwd=cwd, start_new_session=True,
                            stdin=subprocess.PIPE if interactive else subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def lines():
        pending = b""
        size = 0
        fd = proc.stdout.fileno()
        while select.select([fd], [], [], max(0, deadline - time.monotonic()))[0]:
            if time.monotonic() >= deadline:
                break
            chunk = os.read(fd, 65536)
            if not chunk:
                if pending:
                    yield pending
                return
            size += len(chunk)
            if size > MAX_BYTES:
                raise ValueError("CLI output exceeds size limit")
            records = (pending + chunk).split(b"\n")
            pending = records.pop()
            yield from records
        raise subprocess.TimeoutExpired(args, TIMEOUT)

    try:
        yield proc, lines(), deadline
    finally:
        # A CLI may have started a language server or another child.
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        proc.wait()
        proc.stdout.close()
        if proc.stdin is not None:
            proc.stdin.close()


def cli_output(args, env, cwd):
    with command(args, env, cwd) as (proc, lines, deadline):
        data = b"\n".join(lines)
        if proc.wait(timeout=max(0, deadline - time.monotonic())) == 0:
            return data
    return b""


def codex_windows(result):
    windows = {}
    default = obj(result.get("rateLimits"))
    # All Codex workers in this setup use the general subscription pool.
    # A separate Spark allowance cannot block Sol, Astra or Terra.
    general = obj(obj(result.get("rateLimitsByLimitId")).get("codex")) or default
    if general:
        group = general
        for slot in ("primary", "secondary"):
            raw = obj(group.get(slot))
            if not raw:
                continue
            duration = raw.get("windowDurationMins")
            name = {300: "5h", 10080: "Weekly"}.get(duration) if type(duration) is int else None
            if name is None:
                name = f"{duration} min" if type(duration) is int and duration > 0 else slot.capitalize()
            if name in windows:
                name = f"{name} ({slot})"
            windows[name] = (as_remaining(raw.get("usedPercent")), timestamp(raw.get("resetsAt")))
    return windows


def collect_codex(env, cwd):
    path = find_cli("codex", env)
    if path is None:
        return None
    with command([path, "app-server", "--listen", "stdio://"], env, cwd, interactive=True) as (
            proc, lines, _):
        def send(request):
            proc.stdin.write(json.dumps(request).encode() + b"\n")
            proc.stdin.flush()

        send({"id": 1, "method": "initialize",
              "params": {"clientInfo": {"name": "headroom", "version": "1.0"}}})
        initialized = False
        for line in lines:
            try:
                message = obj(json.loads(line))
            except ValueError:
                continue
            if message.get("id") == 1 and not initialized:
                if "result" not in message:
                    return None
                initialized = True
                send({"method": "initialized"})
                send({"id": 2, "method": "account/rateLimits/read"})
            elif initialized and message.get("id") == 2:
                return int(time.time()), codex_windows(obj(message.get("result")))
    return None


def gemini_windows(response):
    command_result = obj(response.get("command"))
    if response.get("status") != "SUCCESS" or command_result.get("name") not in ("/usage", "usage"):
        return {}
    windows = {}
    for group in map(obj, items(obj(command_result.get("data")).get("groups"))):
        group_name = label(group.get("name"))
        group_key = group_name.casefold()
        if group_key not in ("gemini", "gemini models"):
            continue
        for bucket in map(obj, items(group.get("buckets"))):
            window = label(bucket.get("window"))
            name = label(bucket.get("name"))
            parts = list(dict.fromkeys(filter(None, (group_name, name, window))))
            if len(parts) == 1:
                bucket_id = label(bucket.get("id"))
                if not bucket_id:
                    continue
                parts.append(bucket_id)
            name = " · ".join(parts)
            fraction = bucket.get("remaining_fraction")
            remaining = (round(100 * fraction, 5)
                         if type(fraction) in (int, float) and 0 <= fraction <= 1 else None)
            if bucket.get("disabled"):
                remaining = None
            if name in windows:
                bucket_id = label(bucket.get("id"))
                if not bucket_id:
                    continue
                name = f"{name} ({bucket_id})"
            if remaining is None:
                continue
            short = name
            if group_key in ("gemini", "gemini models"):
                short = {"weekly": "Weekly", "5h": "5h"}.get(window.casefold(), name)
            windows[short if short not in windows else name] = (remaining, timestamp(bucket.get("reset_time")))
    return windows


def collect_gemini(env, cwd):
    path = find_cli("agy", env)
    if path is None:
        return None
    version = re.fullmatch(rb"(\d+)\.(\d+)\.(\d+)", cli_output([path, "--version"], env, cwd).strip())
    # 1.1.11 introduced non-generative handling of /usage in print mode.
    if version is None or tuple(map(int, version.groups())) < (1, 1, 11):
        return None
    output = cli_output([path, "-p", "/usage", "--output-format", "json",
                         "--print-timeout", "15s"], env, cwd)
    return int(time.time()), gemini_windows(obj(json.loads(output))) if output else {}


def claude_control_windows(response):
    data = obj(obj(response).get("response"))
    if data.get("subtype") != "success" or data.get("request_id") != "headroom-usage":
        return {}
    usage = obj(data.get("response"))
    if usage.get("rate_limits_available") is not True:
        return {}
    limits = obj(usage.get("rate_limits"))
    # These two windows apply to the subscription across models. A model-specific
    # allowance cannot stand in for the provider-wide budget used by the slider.
    windows = {}
    for key, name in (("five_hour", "5h"), ("seven_day", "Weekly")):
        window = obj(limits.get(key))
        remaining = as_remaining(window.get("utilization"))
        if remaining is not None:
            windows[name] = (remaining, timestamp(window.get("resets_at")))
    return windows


def claude_subscription(home, env, cwd):
    path = find_cli("claude", env)
    if path:
        args = [path, "--safe-mode", "--no-session-persistence", "-p",
                "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]
        try:
            with command(args, env, cwd, interactive=True) as (proc, lines, _):
                request = {"type": "control_request", "request_id": "headroom-usage",
                           "request": {"subtype": "get_usage", "skip_behaviors": True}}
                proc.stdin.write(json.dumps(request).encode() + b"\n")
                proc.stdin.close()
                for line in lines:
                    event = obj(json.loads(line))
                    if event.get("type") == "control_response":
                        windows = claude_control_windows(event)
                        if windows:
                            return int(time.time()), windows
                        break
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
    return collect_claude(home)


def collect_claude(home):
    # Solo writes these fields from Claude Code's statusline input.
    solo_dir = Path(os.environ.get("SOLO6_DATEN") or home / ".claude/solo-daten")
    solo = read_json(solo_dir / "limit.json")
    solo_windows = {}
    if solo.get("version") == 1:
        for name, key, _ in CLAUDE_WINDOWS:
            raw = obj(solo.get(key))
            if raw:
                solo_windows[name] = (as_remaining(raw.get("prozent")), timestamp(raw.get("reset")))

    # Claude Desktop keeps genuine plan samples with millisecond timestamps.
    app = read_json(home / "Library/Application Support/Claude/plan-usage-history.json")
    now = time.time()
    candidates = [(timestamp(solo.get("zeit")), solo_windows)]
    if app.get("version") in (1, 2):
        for sample in map(obj, items(app.get("samples"))):
            millis = sample.get("t")
            if type(millis) not in (int, float) or not 0 < millis <= (now + 5) * 1000:
                continue
            used = obj(sample.get("u"))
            windows = {name: (as_remaining(used[key]), None) for name, _, key in CLAUDE_WINDOWS
                       if key in used}
            candidates.append((timestamp(millis / 1000), windows))
    valid = [(at, windows) for at, windows in candidates
             if at and at <= now + 5 and any(p is not None for p, _ in windows.values())]
    return max(valid, key=lambda candidate: candidate[0], default=None)


def update_provider(previous, sample):
    if not sample:
        return previous
    at, windows = sample
    old_at = timestamp(previous.get("sampledAt")) or 0
    if at < old_at or not any(remaining is not None for remaining, _ in windows.values()):
        return previous
    before = {w["name"]: w for w in map(obj, items(previous.get("windows")))
              if isinstance(w.get("name"), str)}
    updated = []
    for name, (remaining, reset) in windows.items():
        old = before.get(name, {})
        old_reset = timestamp(old.get("resetsAt"))
        history = {}
        for point in map(obj, items(old.get("history"))):
            seen, amount = timestamp(point.get("at")), percent(point.get("remaining"))
            if seen and seen <= at and amount is not None:
                history[seen] = amount
        if old_reset and old_reset <= at and (old_at < old_reset or (reset and reset > old_reset)):
            history = {seen: amount for seen, amount in history.items() if seen >= old_reset}
        if remaining is not None:
            history[at] = remaining
        updated.append({"name": name, "remaining": remaining, "resetsAt": reset,
                        "history": [{"at": seen, "remaining": history[seen]}
                                    for seen in sorted(history)[-HISTORY_LIMIT:]]})
    return {"sampledAt": at, "windows": updated}


def atomic_write(path, data):
    fd, temp = tempfile.mkstemp(dir=path.parent, prefix=".usage-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as output:
            json.dump(data, output, ensure_ascii=True, allow_nan=False, separators=(",", ":"))
            output.write("\n")
            output.flush()
            os.fsync(output.fileno())
        os.replace(temp, path)
    finally:
        try:
            os.unlink(temp)
        except FileNotFoundError:
            pass


def refresh(home):
    directory = home / "Library/Application Support/Headroom/Subscriptions"
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    cache = directory / "usage.json"
    # The lock file's mtime tracks attempts, even when every provider failed.
    fd = os.open(directory / ".refresh.lock", os.O_CREAT | os.O_RDWR, 0o600)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        state = os.fstat(fd)
        if state.st_size and cache.is_file() and 0 <= time.time() - state.st_mtime < THROTTLE:
            return
        if not state.st_size:
            os.write(fd, b"1")
        os.utime(fd)
        previous = obj(read_json(cache).get("providers"))
        updated = {}
        env = gui_env(home)
        with tempfile.TemporaryDirectory(prefix="headroom-subscriptions-") as cwd:
            collectors = (lambda: collect_codex(env, cwd), lambda: claude_subscription(home, env, cwd),
                          lambda: collect_gemini(env, cwd))
            for provider, collect in zip(PROVIDERS, collectors):
                try:
                    sample = collect()
                except (OSError, subprocess.SubprocessError, ValueError, RecursionError):
                    sample = None
                old = obj(previous.get(provider)) or {"sampledAt": 0, "windows": []}
                updated[provider] = update_provider(old, sample)
        if updated != previous:
            atomic_write(cache, {"providers": updated})
    finally:
        os.close(fd)


if __name__ == "__main__":
    refresh(Path.home())
