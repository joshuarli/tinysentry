##! Run service-independent upstream tests from trusted editable checkouts.

proc checkout(app: Str, directory: Str) -> Result[Path, Error] {
  guard directory.starts_with("/") and !(":" in directory) else { fail f"expected absolute {app} checkout path without a colon" }
  let root = fp"{directory}".resolve()?
  let pins = json.decode(p"reference/pins.json".read_text()?)?
  let commit = json.get(pins, ["upstream", app, "commit"], null).require(Str)?
  let actual = (run.text git -C $root rev-parse HEAD).trim()
  guard actual == commit and fp"{root}/.git".exists() else { fail f"expected {app} checkout at {commit}" }
  Ok(root)
}

proc main() {
  guard args.is_empty() or args == ["trace"] else { fail "unknown development workload" }
  let sentry = checkout("sentry", e"TINYSENTRY_SENTRY_SRC"?)?
  if args == ["trace"] {
    let python = e"TINYSENTRY_SENTRY_PYTHON"?
    guard python.starts_with("/") else { fail "expected absolute Sentry Python path" }
    let root = p".".resolve()?
    let module = f"{sentry}/tests/sentry/api/endpoints/test_organization_traces.py"
    let cases = [f"{module}::test_process_breakdowns", f"{module}::test_build_breakdown_error", f"{module}::test_quantize_range_error"]
    env ({PYTHONPATH: f"{sentry}/src:{sentry}:{root}/tests/upstream", PYTEST_DISABLE_PLUGIN_AUTOLOAD: "1",
          PYTEST_ADDOPTS: "", SENTRY_DSN: "", SENTRY_SKIP_SERVICE_VALIDATION: "1"}) {
      run $python -B -P -m pytest -q -c /dev/null --noconftest -p native_trace -p no:cacheprovider @cases
    }
  } else {
    let snuba = checkout("snuba", e"TINYSENTRY_SNUBA_SRC"?)?
    env ({PYTHONPATH: f"{sentry}/src:{snuba}", PYTEST_DISABLE_PLUGIN_AUTOLOAD: "1", PYTEST_ADDOPTS: ""}) {
      let suites = [fp"{sentry}/tests/sentry/utils/test_iterators.py", fp"{sentry}/tests/sentry/utils/test_math.py",
                    fp"{snuba}/tests/utils/test_iterators.py", fp"{snuba}/tests/utils/test_registered_class.py"]
      run .work/tmp/pytest-env/bin/python -B -P -X pycache_prefix=/dev/null -m pytest -c /dev/null --noconftest --import-mode=importlib -p no:cacheprovider -q @suites
    }
  }
}

main()
