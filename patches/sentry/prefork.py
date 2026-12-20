"""Experimental Linux entry point for the pinned Sentry consumer CLI."""

import gc
import json
import os
import signal
import sys
import time
from inspect import unwrap
from pathlib import Path

command: list[str]


def read_commands() -> dict[str, list[str]]:
    commands = json.loads(Path("/consumers.json").read_text())
    if not isinstance(commands, dict) or len(commands) != 14:
        raise ValueError("expected fourteen consumers")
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
    from django.db import connections

    if any(db.connection is not None for db in connections.all(initialized_only=True)):
        raise RuntimeError("database connection open before fork")
    if len(os.listdir("/proc/self/task")) != 1:
        raise RuntimeError("threads active before fork")
    for fd in Path("/proc/self/fd").iterdir():
        if int(fd.name) > 2 and fd.is_socket():
            raise RuntimeError("socket open before fork")


def split() -> None:
    global command
    commands = read_commands()
    gc.collect()
    gc.freeze()
    check_parent()
    children: dict[int, str] = {}
    stops = {signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGQUIT}
    signals = stops | {signal.SIGCHLD}
    mask = signal.pthread_sigmask(signal.SIG_BLOCK, signals)
    try:
        for name, args in commands.items():
            if stops.intersection(signal.sigpending()):
                break
            pid = os.fork()
            if not pid:
                children.clear()
                signal.pthread_sigmask(signal.SIG_SETMASK, mask)
                command = args
                return
            children[pid] = name
            print(f"started {name} pid={pid}", flush=True)
        while (reason := signal.sigwait(signals)) == signal.SIGCHLD:
            pid, status = os.waitpid(-1, os.WNOHANG)
            if pid in children:
                raise RuntimeError(f"{children.pop(pid)} exited unexpectedly ({status})")
        print(f"stopping consumers on {reason.name}", file=sys.stderr)
    finally:
        for pid in children:
            os.kill(pid, signal.SIGTERM)
        failed = []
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
            if os.waitstatus_to_exitcode(status) not in (0, -signal.SIGTERM):
                failed.append(name)
        if failed:
            raise RuntimeError(f"shutdown failed for {failed}")
    signal.signal(reason, signal.SIG_DFL)
    signal.raise_signal(reason)
    signal.pthread_sigmask(signal.SIG_UNBLOCK, {reason})
    raise RuntimeError("shutdown signal was not delivered")


def consume() -> None:
    from sentry.runner.commands.run import basic_consumer

    with basic_consumer.make_context("consumer", command) as ctx:
        if basic_consumer.callback is None:
            raise RuntimeError("consumer callback missing")
        ctx.invoke(unwrap(basic_consumer.callback), **ctx.params)


if __name__ == "__main__":
    missing = []
    for name in read_commands():
        try:
            Path(f"/tmp/{name}.health").unlink()
        except FileNotFoundError:
            missing.append(name)
    if missing:
        raise SystemExit(f"missing heartbeats for {missing}")
