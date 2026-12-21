use rollup

test proc_memory_fields_do_not_double_count_private_pages {
  let rows = ["Pss_Anon: 100 kB", "Pss_File: 20 kB", "Pss_Shmem: 3 kB", "Private_Dirty: 90 kB", "Private_Clean: 5 kB"]
  let sample = rollup.parse([@rows, "Pss:     125 kB", "SwapPss: 7 kB"])?
  assert sample.pss_kib == 125
  assert sample.private_dirty_kib == 90
  assert sample.anon_kib == 100
  assert rollup.parse(rows) is Err(_)
  for bad in ["Pss: 122 kB", "Pss: 126 kB", "Pss: 123 B", "Pss: -1 kB"] {
    assert rollup.parse([@rows, bad]) is Err(_)
  }
  assert rollup.parse([@rows, "Pss: 123 kB", "Pss: 123 kB"]) is Err(_)
}

test offline_startup_accounts_for_the_full_profile {
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let services = json.get(profile, ["services"], {}).require(Record)?
  var processes = 0
  var pss = 0
  var python = 0
  var dirty = 0
  let names = collect {
    for line in p"reference/offline-startup.jsonl".read_lines()? {
      let row = json.decode(line)?
      let name = json.get(row, ["service"], "").require(Str)?
      let start = json.get(row, ["start_ms"], -1).require(Int)?
      let ready = json.get(row, ["healthy_ms"], -1).require(Int)?
      let check = json.get(services, [name, "healthcheck"], {}).require(Record)?
      assert start >= 0 and start < 195000
      if check.keys().is_empty() {
        assert ready == -1
      } else {
        assert start < ready and ready <= 195000
      }
      processes += json.get(row, ["python_processes"], null).require(Int)?
      pss += json.get(row, ["pss_kib"], null).require(Int)?
      python += json.get(row, ["python_pss_kib"], null).require(Int)?
      dirty += json.get(row, ["python_private_dirty_kib"], null).require(Int)?
      yield name
    }
  }
  assert names.len() == 53
  assert set.from(names) == set.from(services.keys())
  assert processes == 84
  assert pss == 15607251
  assert python == 13568751
  assert dirty == 12971412
}

test runtime_separates_daemons_and_rejects_partial_samples { |ctx|
  let root = test.temp_dir(ctx, name: "runtime")?
  let procs = fp"{root}/containerd.service/cgroup.procs"
  for unit in ["docker", "containerd"] {
    fp"{root}/{unit}.service".mkdir()
  }
  fp"{root}/docker.service/cgroup.procs".write("1\n")
  procs.write("2\n3\n4\n")
  let names = ["dockerd", "containerd", "containerd-shim-runc-v2", "containerd-shim-runc-v2"]
  for i in range(names.len()) {
    let dir = fp"{root}/{i + 1}"
    dir.mkdir()
    let name = names[i]
    run ln -s $name fp"{dir}/exe"
    fp"{dir}/smaps_rollup".write(f"Pss: {i + 1} kB\n")
  }
  let sample = rollup.runtime(root, root, 2)?
  assert sample.dockerd_kib == 1 and sample.containerd_kib == 2
  assert sample.shims_kib == 7 and sample.shims == 2
  assert rollup.runtime(root, root, 3) is Err(_)
  procs.write("2\n3\n3\n")
  assert rollup.runtime(root, root, 2) is Err(_)
}
