"""Linux fork fixture with one failing child and one waiting sibling."""

import signal
from uuid import uuid4

from patches.sentry.prefork import fork_worker

prefix = uuid4().hex
role, = fork_worker({f"{prefix}-waiting": ["wait"], f"{prefix}-fault": ["exit"]})
if role == "wait":
    signal.pause()
raise SystemExit(7)
