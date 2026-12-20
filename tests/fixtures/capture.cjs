const Sentry = require("@sentry/node");

Sentry.init({
  dsn: "http://0123456789abcdef0123456789abcdef@127.0.0.1/1",
  defaultIntegrations: false,
  serverName: "fixture",
  environment: "synthetic",
  release: "checkout@1.0.0",
  transport: () => ({
    send: async ([, items]) => {
      for (const [header, event] of items) {
        if (header.type === "event") console.log(JSON.stringify(event));
      }
      return {statusCode: 200};
    },
    flush: async () => true,
  }),
});

function checkout() {
  Sentry.captureException(new TypeError("synthetic cart"));
}

checkout();
Sentry.close(5000).then(flushed => { if (!flushed) process.exitCode = 1; });
