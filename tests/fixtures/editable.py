"""Exercise the public chunking helpers from the runtime images."""

import sys

if sys.argv[1] == "web":
    from sentry.utils.iterators import chunked
elif sys.argv[1] == "snuba-api":
    from snuba.utils.iterators import chunked
else:
    raise ValueError("unknown application")

expected = {"original": [[1, 2], [3]], "edited": [[2, 1], [3]]}
assert list(chunked([1, 2, 3], 2)) == expected[sys.argv[2]]
