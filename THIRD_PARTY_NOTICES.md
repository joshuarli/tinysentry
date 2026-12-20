# Third-party notices

The [Apache License 2.0](LICENSE) covers independently authored TinySentry
tooling. The following notices identify material included in this source
tree and the upstream projects to which its patches apply.

## Self-hosted Sentry

The normalized [Compose configurations](reference/compose/) come from
the self-hosted Compose file and environment defaults. The reference
inventory also includes configuration and schema information derived
from the sources below. See the [extraction method](docs/p0-reference.md#method).

| Source and applicable terms | Copyright notice | Use in this tree |
|---|---|---|
| [Self-hosted 26.12.1](https://github.com/getsentry/self-hosted/blob/30b769c563c717b31f47da2a4f8c11748bfff63c/LICENSE.md) | Copyright 2016-2024 Functional Software, Inc. dba Sentry | Compose configurations, installation facts and integration test inputs |
| [Sentry 26.12.1](https://github.com/getsentry/sentry/blob/af516a4c77469b3661ccc3f08a8d2756dcad9882/LICENSE.md) | Copyright 2008-2024 Functional Software, Inc. dba Sentry | Reference data and the [initializer patch](patches/sentry/prefork.patch) |
| [Snuba 26.12.1](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/LICENSE.md) | Copyright 2018-2024 Functional Software, Inc. dba Sentry | Reference data and the [consumer patch](patches/snuba/reexec.patch) |

Each link gives the Functional Source License 1.1 with the Apache 2.0
future license for that revision. Its terms apply to copies, modifications
and derivatives of the corresponding upstream software. Keep the upstream
notices and license terms with any redistribution. The patches are local
changes. No trademark rights are granted by TinySentry.

The development inventory also draws on
[devservices 1.6.1](https://github.com/getsentry/devservices/blob/c7a55c15b6c363e286494f8f56c29bf179047ec2/LICENSE.md)
under Apache 2.0.

## Bootstrap tools

[Buildlib's task launcher](https://github.com/laputa-systems/buildlib/blob/57aabfcf3b933e810193cf271f84a95f17e5ae0f/bootstrap/buildlib-tasks)
is included unchanged as `bootstrap/buildlib-tasks`. Copyright 2026
Joshua Li. [Apache License 2.0](LICENSE).

`scripts/xsh/xsh-run` adapts the
[bootstrap launcher](https://github.com/joshuarli/usr/blob/70112e883d70dc6b3522abeb1f08efcfca21c8d5/bootstrap/xsh-run)
to check startup of both XSH and xsht. The
[XSH license grant](https://github.com/laputa-systems/xsh/blob/d2497ccc1920fe272f45e266f2b4661c21cf3f44/README.md#license)
includes the pinned XSH revision. The following notice applies to XSH code.

### MIT License

Copyright (c) 2026 Joshua Li and XSH contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
