"""Share initialized Snuba datasets before starting per-process clients."""

import sys
from importlib import import_module

from prefork import check_heartbeats, fork_worker, read_commands


def start() -> None:
    from snuba.core.initialize import initialize_snuba

    initialize_snuba()
    command, *args = fork_worker(read_commands(18))
    sys.argv = ["snuba", command, *args]
    module = command.replace("-", "_")
    entry = getattr(import_module(f"snuba.cli.{module}"), module)
    entry.main(args=args, prog_name=f"snuba {command}")


if __name__ == "__main__":
    if sys.argv[1:] == ["health"]:
        check_heartbeats(18)
    else:
        start()
