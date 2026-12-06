# Benchmarks

Micro-benchmarks for `eth.rb`. They exist so that every performance claim in
[docs/PERFORMANCE.md](../docs/PERFORMANCE.md) can be re-measured instead of
taken on trust.

Stdlib `benchmark` only — no new gem dependency, so `Gemfile`, the gemspec and
the CI workflow are untouched.

## Running

```shell
rake bench                  # every suite
rake bench:run[abi]         # one suite: abi | util | rlp_key_tx
rake bench:compare          # previous run vs latest run, per case
```

Or directly, which is useful when bisecting:

```shell
ruby benchmark/bench_abi.rb
```

## Suites

| File | Covers |
| --- | --- |
| `bench_abi.rb` | `Abi.encode` / `Abi.decode`, `Abi::Decoder` branches, `Abi::Type.parse`, `Type#size` / `#dynamic?` |
| `bench_util.rb` | `Util.zpad_int`, `Util.hex?` / `#prefixed?`, `Util.keccak256`, `Address#checksummed` |
| `bench_rlp_key_tx.rb` | `Rlp.encode` / `#decode` and the `Sedes.infer` split, `Key` context construction, `Tx.new` / `#sign` / `#hex` / `Tx.decode` |

Each suite appends one JSON line per run to `benchmark/results/<suite>.jsonl`
(gitignored). `rake bench:compare` reads the last two lines.

## Reading the numbers

- `us/op` is wall-clock microseconds per iteration, measured with
  `Process::CLOCK_MONOTONIC` after a discarded warm-up and a `GC.start`.
- Absolute values are machine-specific. This checkout was measured on
  Windows with Ruby 4.0.6; GitHub runners and other platforms will differ.
  Only ratios between cases in the same run are meaningful across machines.
- Cases labelled `floor:` are not the library's code. They are candidate
  implementations, verified equal to the current one by a guard in the same
  file, and they exist to show the ceiling of a proposed change. A floor case
  that gets slower than the current case means the proposal is not worth it.
- Cases labelled `uncached` bypass the library's cache (e.g.
  `Type.parse ... (uncached parser)` calls the private parser directly) and
  exist so a cache can be measured from both sides. Cases labelled `(cached)`
  are the public path.
- Cases labelled `UNSAFE` exist to document cost, not to be chased.

## Guards

Every suite asserts its own fixtures before timing anything, and aborts rather
than reporting a misleading number:

- `bench_util.rb` checks that the candidate `checksummed` implementation is
  byte-identical to the current one on the EIP-55 reference vectors.
- `bench_util.rb` checks that a reused `Digest::Keccak` instance is in fact
  unsafe, so the "do not cache it" conclusion stays founded.
- `bench_rlp_key_tx.rb` checks that `Tx.decode` round-trips the fixture
  transaction, so the decode case measures a decode and not an error path.

## Known traps in this harness

Documented because each one cost a debugging round while writing the suites:

- **Never edit the iteration counts with a naive regex.** A replacement that
  turned `n: 2000` into `n: 2000_000` silently made a suite take 26 minutes
  instead of seconds. Ruby accepts `2000_000` as a numeric literal, so nothing
  fails — the suite just runs a thousand times more work. Re-read the `n:`
  values after any bulk edit.
- **A background suite keeps spawning its next stage after you kill the
  current one.** A `for s in ... ; ruby bench_$s.rb; done` loop loses its ruby
  child when killed, but the parent shell starts the next suite. The stray
  process then competes for a core and every later measurement comes out about
  half as fast, which looks exactly like a regression. Before trusting a
  comparison, confirm no ruby process is left running.
- **Piping or redirecting a suite hides all progress.** Output is buffered
  until exit, so a long run looks like a hang. The harness sets `$stdout.sync`.
- **One sample is not a measurement.** Two runs of identical code differed by
  up to 2.3x, and a noise-dominated comparison (spread 4.61 against a 1.2x
  effect) cannot support a conclusion in either direction. `rake bench:compare`
  marks such rows `~` and never `+`/`-`.
- **Fixture objects must not be frozen if the library mutates them.**
  `Eth::Abi::Type#size` memoizes into `@size` and `#nested_sub` into
  `@nested_sub`, so a frozen parsed type raises `FrozenError` on first use.
  `Tx.sanitize_list` rewrites its argument in place, so a frozen access list
  raises `FrozenError` inside `Tx.new`. Strings are frozen; types and access
  lists are not.
- **`Tx#sign` returns the transaction hash and mutates the receiver.** Only
  `Tx#hex` on the transaction object yields the raw payload that
  `Tx.decode` accepts. Chaining `.hex` onto the return value of `sign` calls
  `String#hex` and produces an `Integer`, which `Tx.decode` then hands to
  `Util.prefixed?` and raises `NoMethodError`.
- **An access list is an array of `[address, [storage_keys]]` pairs**, not a
  hash of symbols. `Tx.estimate_intrinsic_gas` calls `entry.last`; on a hash
  that returns the last value and then fails.
- **The harness refuses to measure the wrong code.** `EthBench.load_library!`
  verifies that `eth` was loaded from this checkout and not from an installed
  gem, because an installed `eth` earlier on the load path silently wins when
  `ROOT` is off by one directory.
