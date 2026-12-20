const Sentry = require("@sentry/node");
Sentry.init({ release: "tinysentry@1.0.0", environment: "fixture", serverName: "fixture" });
console.log(Sentry.captureException(new Error("tinysentry-node")));
Sentry.close(10000).then(flushed => { if (!flushed) process.exitCode = 1; });
