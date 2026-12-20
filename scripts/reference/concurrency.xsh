##! Change the generated configuration only while the full instance is stopped.
use profiles
use receipts

proc main() {
  guard args == ["inline"] or args == ["standard"] or args == ["compact"] else { fail "expected inline, compact or standard" }
  let root = p".work/tmp/tinysentry"
  guard fp"{root}/.initialized".read_text()? == "feature-complete\n" else { fail "requires a full instance" }
  let file = fp"{root}/sentry/sentry.conf.py"
  let source = fp"{root}/sentry/sentry.conf.example.py".read_text()?
  guard bytes.from_text(source).sha256().hex() == "1dd3ef0186c95a3a4197651671e1e543722fb3a5bc508696f8ddad42f0bb9063" else {
    fail "unexpected Sentry configuration template"
  }
  let inline = source + "\nKAFKA_CONSUMER_FORCE_DISABLE_MULTIPROCESSING = True\nSENTRY_WEB_OPTIONS['workers'] = 1\n"
  let compact = profiles.compact_config(inline)?
  let current = file.read_text()?
  guard current in [source, inline, compact.previous, compact.current] else { fail "refusing to replace customized configuration" }
  let running = run.text docker --host "unix:///var/run/docker.sock" ps --quiet --filter "label=com.docker.compose.project=tinysentry"
  guard running.trim().is_empty() else { fail "stop the full instance before changing concurrency" }
  let target = if args == ["compact"] { compact.current } else if args == ["inline"] { inline } else { source }
  if args == ["compact"] {
    let _ = run.text sqlite3 -init /dev/null -batch -bail -nofollow ":memory:" "CREATE TABLE probe(n INTEGER) STRICT;"
  } else if current == compact.current {
    receipts.configure(receipts.database()?, p"patches/taskbroker/remove-receipts.sql")
  }
  file.write_atomic(target)
  run chmod 644 $file
}

main()
