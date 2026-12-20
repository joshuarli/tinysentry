"""Linux consumer supervision and the pinned Sentry CLI entry point."""

import gc
import json
import os
import signal
import sys
import time
from inspect import unwrap
from pathlib import Path

command: list[str]


def read_commands(count: int) -> dict[str, list[str]]:
    commands = json.loads(Path("/consumers.json").read_text())
    if not isinstance(commands, dict) or len(commands) != count:
        raise ValueError(f"expected {count} consumers")
    for name, args in commands.items():
        if not (
            name.isascii()
            and name.replace("-", "").isalnum()
            and isinstance(args, list)
            and all(isinstance(arg, str) for arg in args)
            and f"/tmp/{name}.health" in args
        ):
            raise ValueError("invalid consumer command")
    return commands


def check_parent() -> None:
    if len(os.listdir("/proc/self/task")) != 1:
        raise RuntimeError("threads active before fork")
    for fd in Path("/proc/self/fd").iterdir():
        if int(fd.name) > 2 and fd.is_socket():
            raise RuntimeError("socket open before fork")


def signal_pool(pid: int, sig: int) -> bool:
    try:
        os.killpg(pid, sig)
    except ProcessLookupError:
        return False
    return True


def fork_worker(commands: dict[str, list[str]]) -> list[str]:
    gc.collect()
    gc.freeze()
    recovery = os.environ.pop("TINYSENTRY_CHILD_RECOVERY", "off")
    if recovery not in ("off", "once"):
        raise ValueError("expected off or once for child recovery")
    replaced: set[str] = set()
    children: dict[int, str] = {}
    stops = {signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGQUIT}
    signals = stops | {signal.SIGCHLD}
    mask = signal.pthread_sigmask(signal.SIG_BLOCK, signals)
    try:
        pending = list(reversed(commands))
        while True:
            while pending and not stops.intersection(signal.sigpending()):
                name = pending.pop()
                Path(f"/tmp/{name}.health").unlink(missing_ok=True)
                check_parent()
                pid = os.fork()
                if not pid:
                    children.clear()
                    if recovery == "once":
                        os.setpgid(0, 0)
                    signal.pthread_sigmask(signal.SIG_SETMASK, mask)
                    return commands[name]
                children[pid] = name
                print(f"started {name} pid={pid}", flush=True)
            reason = signal.sigwait(signals)
            if reason in stops:
                break
            while children:
                pid, status = os.waitpid(-1, os.WNOHANG)
                if not pid:
                    break
                name = children.pop(pid)
                if recovery == "once" and signal_pool(pid, signal.SIGTERM):
                    raise RuntimeError(f"{name} left a live process group")
                if recovery == "off" or name in replaced:
                    raise RuntimeError(f"{name} exited unexpectedly ({status})")
                print(f"replacing {name} pid={pid} status={status}", flush=True)
                replaced.add(name)
                pending.append(name)
        print(f"stopping consumers on {reason.name}", file=sys.stderr)
    finally:
        for pid in children:
            os.kill(pid, signal.SIGTERM)
        failed = []
        draining = {}
        deadline = time.monotonic() + 45
        while children:
            pid, status = os.waitpid(-1, os.WNOHANG)
            if not pid:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise TimeoutError(f"shutdown stalled for {list(children.values())}")
                signal.sigtimedwait({signal.SIGCHLD}, remaining)
                continue
            name = children.pop(pid)
            if recovery == "once" and signal_pool(pid, 0):
                draining[pid] = name
            code = os.waitstatus_to_exitcode(status)
            if code not in (0, -signal.SIGTERM):
                failed.append(f"{name} exited with {code}")
        deadline = min(deadline, time.monotonic() + 2)
        while draining and time.monotonic() < deadline:
            time.sleep(0.05)
            draining = {pid: name for pid, name in draining.items() if signal_pool(pid, 0)}
        for pid, name in draining.items():
            if signal_pool(pid, signal.SIGTERM):
                failed.append(f"{name} left a live process group")
        if failed:
            raise RuntimeError(f"shutdown failed for {failed}")
    signal.signal(reason, signal.SIG_DFL)
    signal.raise_signal(reason)
    signal.pthread_sigmask(signal.SIG_UNBLOCK, {reason})
    raise RuntimeError("shutdown signal was not delivered")


def split() -> None:
    global command
    from django.db import connections

    if any(db.connection is not None for db in connections.all(initialized_only=True)):
        raise RuntimeError("database connection open before fork")
    command = fork_worker(read_commands(14))


def consume() -> None:
    from sentry.runner.commands.run import basic_consumer

    with basic_consumer.make_context("consumer", command) as ctx:
        if basic_consumer.callback is None:
            raise RuntimeError("consumer callback missing")
        ctx.invoke(unwrap(basic_consumer.callback), **ctx.params)


def check_heartbeats(count: int) -> None:
    missing = []
    for name in read_commands(count):
        try:
            Path(f"/tmp/{name}.health").unlink()
        except FileNotFoundError:
            missing.append(name)
    if missing:
        raise SystemExit(f"missing heartbeats for {missing}")


if __name__ == "__main__":
    check_heartbeats(14)
