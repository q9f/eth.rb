# Performance

Status: **implemented**. Stages 1–3 of the plan below are in `lib/`, measured,
and re-verified against the baseline. The corresponding GitHub issue list is in
[PERFORMANCE_ISSUES.md](./PERFORMANCE_ISSUES.md) (draft, not yet filed).

Every number in this document was produced by the three suites in
[`benchmark/`](../benchmark/README.md), and every claim can be re-measured. The
suites append to `benchmark/results/` (gitignored); the curated before/after
tables below are the record.

## Summary of what changed

| Item | File | Change |
| --- | --- | --- |
| P0-1 | `lib/eth/abi/decoder.rb` | address branch builds the lowercase hex directly |
| P0-2 | `lib/eth/address.rb` | `checksummed` compares bytes instead of 40 regex scans |
| P0-3 | `lib/eth/abi/type.rb` | `Type.parse` caches parsed types by type string |
| P1-1 | `lib/eth/util.rb` | `zpad_int`/`serialize_int_to_big_endian` pack directly |
| P1-2 | `lib/eth/util.rb` | `hex?`/`prefixed?` return Booleans (**API change**) |
| P1-3 | `lib/eth/abi/type.rb` | `#size` memoizes with an explicit done flag |
| P2-1 | `lib/eth/rlp/encoder.rb` | single-pass encoder for integers/strings/arrays |
| P2-2 | `lib/eth/key.rb` | one shared randomized context; no wasted key-pair |
| — | `lib/eth/abi.rb` | `Abi.decode` accepts pre-parsed `Type`s, like `encode` |

Two hard constraints were kept: the RLP/ABI encoding contracts (UTF-8 vs
binary output encodings) are unchanged, and secp256k1 context randomization was
not removed (see the P2-2 deliberate decision).

## Baseline and post-change measurements

Measured on Windows, Ruby 4.0.6, `eth` 0.5.19, single process, single thread.
The suites take the median of 5 independent samples per case. "Before" is the
untouched library (`2026-12-05T16:38Z`); "after" is this checkout
(`2026-12-05T18:44Z`). Absolute values are machine-specific; only ratios
between cases in one run compare across machines.

Significance follows `EthBench.compare`: a change counts only when the ratio
clears the larger of the two sample spreads. Two runs of identical code on this
platform differed by 1.03x to 2.31x across 25 cases, so rows listed without a
significance note are direction-only evidence.

Because the two suites ran minutes apart on a busy machine, the key results
were also re-measured with a *paired, interleaved* probe (seven rounds,
alternating which library runs first, each library loaded in a fresh process):
`Decoder.type address` x34.5, `Abi.encode 7 mixed` x2.97, `Abi.decode 7 mixed`
x7.83, `Type.parse uint256` x17.4, `Type#dynamic?` on a dynamic tuple x19.5,
`Address#to_s` x4.27, `Util.zpad_int` x4.0, `Util.hex?` x1.98,
`Rlp.encode nested` x4.13, `Key.new(priv:)` x3.37 — every one of those pairs
was faster with the new library. `Rlp.decode nested` (x1.10) and
`Sedes.big_endian_int.deserialize` (x1.05) came out *faster* or mixed, not
slower, which is why the two decode slowdowns below are attributed to noise and
untouched code rather than to a regression.

### ABI

| Case | before us/op | after us/op | ratio | spread | significant |
| --- | ---: | ---: | ---: | ---: | --- |
| `Decoder.type address` | 62.36 | 1.80 | **x34.65** | x1.83 | yes |
| `Abi.encode 7 mixed (type strings)` | 199.28 | 49.13 | **x4.06** | x1.32 | yes |
| `Abi.decode 7 mixed (type strings)` | 282.41 | 53.87 | **x5.24** | x1.43 | yes |
| `Abi.encode dynamic tuple` | 127.48 | 25.03 | **x5.09** | x1.97 | yes |
| `Abi.encode static tuple` | 99.86 | 11.11 | **x8.99** | x1.55 | yes |
| `Abi.decode dynamic tuple` | 138.26 | 25.20 | **x5.49** | x1.46 | yes |
| `Abi.decode static tuple` | 142.25 | 15.91 | **x8.94** | x2.44 | yes |
| `Type#size tuple with dynamic member` | 3.50 | 0.17 | **x20.92** | x1.75 | yes |
| `Type#dynamic? tuple with dynamic member` | 3.22 | 0.23 | **x13.88** | x1.62 | yes |
| `Type#dynamic? static tuple` | 4.18 | 0.36 | **x11.65** | x1.76 | yes |
| `Type.parse uint256` (was the parse; now the cache hit) | 7.71 | 0.24 | x32 | – | see P0-3 |
| `Type.parse inline tuple` (cache hit) | 42.76 | 0.35 | x122 | – | see P0-3 |
| `Type.parse uint256 (uncached parser)` | 7.71 | 3.66 | x2.1 | – | new case |
| `Type.parse inline tuple (uncached parser)` | 42.76 | 16.76 | x2.6 | – | new case |

The `(pre-parsed)` cases are kept: since `Abi.decode` now accepts `Type`
instances, they measure decoding with no parsing at all, instead of the copy
`Type.parse` used to make of a `Type` argument. Because the plain `Type.parse`
cases no longer measure parsing, the two `(uncached parser)` cases were added
to keep the parser's own cost visible.

### Util / Address

| Case | before us/op | after us/op | ratio | spread | significant |
| --- | ---: | ---: | ---: | ---: | --- |
| `Util.zpad_int small` | 9.67 | 1.63 | **x5.95** | x1.77 | yes |
| `Util.zpad_int uint256 max` | 5.80 | 1.96 | **x2.95** | x1.29 | yes |
| `Util.serialize_int_to_big_endian small` | 3.46 | 0.91 | **x3.81** | x1.18 | yes |
| `Util.hex? binary 32B` | 1.04 | 0.51 | **x2.05** | x1.24 | yes |
| `Util.hex? prefixed hex 32B` | 2.37 | 1.29 | **x1.83** | x1.33 | yes |
| `Util.remove_hex_prefix` | 1.10 | 0.56 | **x1.97** | x1.77 | yes |
| `Address#to_s` | 44.99 | 20.09 | **x2.24** | x1.41 | yes |
| `Address#checksummed` (each EIP-55 vector) | 41.3–44.5 | 17.7–19.1 | x2.2–2.4 | ≤x1.35 | yes |
| `Util.prefixed?` | 0.75 | 0.45 | x1.68 | x1.72 | direction only (spread) |

### RLP / Key / Tx

| Case | before us/op | after us/op | ratio | spread | significant |
| --- | ---: | ---: | ---: | ---: | --- |
| `Rlp.encode nested payload (full)` | 25.44 | 5.23 | **x4.86** | x1.13 | yes |
| `Rlp.encode deeply nested lists` | 53.25 | 13.57 | **x3.92** | x1.40 | yes |
| `Rlp.encode big-int payload` | 13.93 | 5.56 | **x2.50** | x1.34 | yes |
| `Key.new (random key pair)` | 67.83 | 26.82 | **x2.53** | x1.34 | yes |
| `Key.new(priv:) from known key` | 104.25 | 65.37 | **x1.59** | x1.46 | yes |
| `Tx.new EIP-1559` | 61.65 | 33.44 | **x1.84** | x1.54 | yes |
| `Tx.new EIP-2930 with access list` | 73.06 | 47.83 | **x1.53** | x1.51 | yes |
| `Tx#sign` | 255.53 | 163.65 | **x1.56** | x1.33 | yes |
| `Tx#hex (signed)` | 72.62 | 32.27 | **x2.25** | x1.19 | yes |
| `Tx.decode(raw hex)` | 346.27 | 215.52 | **x1.61** | x1.55 | yes |
| `Tx.sanitize_address` | 55.06 | 22.97 | **x2.40** | x1.24 | yes |

Rows that got *slower* by more than their spread in the two suite runs:

| Case | before | after | ratio | note |
| --- | ---: | ---: | ---: | --- |
| `Rlp.decode nested payload` | 5.52 | 6.73 | x0.82 | decode path is untouched; the later interleaved probe measured x1.10 the *other* way |
| `Rlp::Sedes.big_endian_int.deserialize 32B` | 1.08 | 1.45 | x0.75 | same, decode path untouched; interleaved probe x1.05 |
| `Digest::Keccak.new(256).digest` | 2.84 | 3.75 | x0.76 | untouched code; interleaved probe x1.18 the other way |
| `Address#checksum (keccak only)` | 4.59 | 5.19 | x0.88 | untouched code; not re-probed, attributed to run-to-run noise |

None of these is a code-path change: the decode path, keccak, and
`Address#checksum` were not edited, and where re-probed the direction flipped.
They are listed so the raw numbers are not hidden.

`Address.new (full validation)` improved (4.92 → 3.12 µs/op) but by less than
its suite spread (x1.59); the interleaved probe measured x1.99 with every pair
faster, so the improvement is real.

`Address#to_s (floor: getbyte loop)` no longer differs meaningfully from
`Address#to_s (current)`: the floor *is* the implementation now. The case is
kept because the guard around it still proves the two agree byte-for-byte.

## Where the time went

### P0-1 `Abi::Decoder` address branch — two keccak rounds per decoded address

`lib/eth/abi/decoder.rb` decoded an address with
`Address.new(Util.bin_to_hex data[12..-1]).to_s.downcase`. `Address.new`
validated and `to_s` re-derived the EIP-55 checksum, so one decoded address cost
two keccak rounds plus two 40-character regex scans — all to produce a lowercase
42-character string that does not depend on the checksum.

Now a 32-byte word is built directly with
`Util.prefix_hex(Util.bin_to_hex(data[12..-1]))`. A word of any other length
still takes the original `Address.new` path, so the pre-existing
`Address::CheckSumError` for short input is preserved verbatim instead of being
silently changed into a `DecodingError`. 2000 random addresses produced zero
differences, and the address spec still passes.

### P0-2 `Address#checksummed` — 40 single-character regex scans

`checksummed` built `unprefixed.chars.zip(checksum.chars)` and ran
`check.match(/[0-7]/)` once per character. It now walks a single loop and
compares `check.getbyte(i) - 48` per position. Output is byte-identical for the
four EIP-55 reference vectors and the fixture address; `bench_util.rb` aborts if
the implementations ever diverge. `matches_any_format?`, `all_uppercase?`, and
`all_lowercase?` were switched to `match?` — they only ever used the truthiness
of the result, and the suite proves it.

`Address#to_s` went from 45.0 to 20.1 µs/op. `Tx.sanitize_address`, which calls
it, went from 55.1 to 23.0 µs/op.

### P0-3 `Abi::Type.parse` cache

`Type.parse` now caches parsed types by type string. Details that matter:

- `konstructor :parse` was removed and `self.parse` written explicitly. A cache
  installed earlier from `class << self` was silently overwritten by the gem's
  `method_added` hook, which is why the first attempt measured a cold cache
  every time.
- The instance parser is private; cache misses go through
  `allocate` + `send(:parse, …)`.
- Only calls with a `String` type and no `components`/`component_name` are
  cached, because a tuple's result is not determined by the type string alone.
- The cache is copy-on-write (`{}.freeze`, swapped with `merge(...).freeze`
  under a `Mutex`), so readers never see a partially built hash and the lock is
  only taken on a miss. It is bounded by `PARSE_CACHE_LIMIT = 1024`; a full
  cache stops caching rather than evicting.
- **The cache is deliberately not frozen and the stored `Type`s are not
  frozen.** Freezing a `Type` would break the `#size` and `#nested_sub`
  memoization this same change relies on, and callers do hold references to the
  returned object. A caller that mutates a returned `Type`'s `components` can
  poison the cache entry; that was judged an acceptable, documented risk for an
  internal cache, and it is why the cache is only used for component-free type
  strings.

**Measurement.** The pre-change comparison `(type strings)` vs `(pre-parsed)`
suggested a 2x encode gain, but the decode half was noise-dominated
(spread 4.61 against a 1.2x effect) and so proved nothing. Before implementing,
a paired, interleaved 15-sample probe was run on the decode case: *every* pair
was slower with type strings than with pre-parsed types, median ratio ×1.317
(319.1 µs vs 253.1 µs), and seven `Type.parse` calls measured 58.09 µs/op —
matching the ~66 µs delta. That is paired/sign-consistent evidence, not a
single-run argument. After implementation the public path is the cache hit
(0.24 µs vs 3.66 µs for the uncached parser; 0.35 µs vs 16.76 µs for an inline
tuple).

`Abi.decode` now also accepts pre-parsed `Type` instances (`Type === t ? t : …`),
matching `Abi.encode`. Without it, a caller who pre-parsed types was still
paying a fresh copy per decode call, and the `(pre-parsed)` benchmark case was
silently measuring that copy.

### P1-1 `Util.zpad_int` / `serialize_int_to_big_endian`

The old path ran `serialize_int_to_big_endian` → `hex?` (regex) →
`Rlp::Sedes::BigEndianInt#serialize` → `int_to_big_endian` → `hex_to_bin`
(regex again). Both now write the bytes with `pack("H*")` and a zero pad.
`hex?` and the `0 <= num <= UINT_MAX` guard are still applied, so error
behavior for out-of-range values is unchanged. Verified for `0`, a small value,
and `2**256 - 1`; `spec/eth/util_spec.rb` covers those boundaries.

### P1-2 `Util.hex?` / `Util.prefixed?` — the most-called helpers

`hex?` now matches `\A(?:0[xX])?[0-9a-fA-F]*\z` with `match?`, folding the
prefix removal into the same regex, and `prefixed?` uses
`start_with?("0x", "0X")`. Every one of the 17 `hex?` call sites in `lib`
used the value as a Boolean only, and so do the 2 `prefixed?` call sites; a
truthiness-equivalence probe confirmed it before the change.

**This is a public API change.** `hex?` returned `MatchData | nil` before and
returns `true | false` after; `prefixed?` likewise. The specs assert
`be_truthy`/`be_falsy` and stay green, but this is noted in `CHANGELOG.md` and
needs a release note. It is the one item in this work that a caller could
notice.

### P1-3 `Type#size` memoization

`@size ||= s` never cached a `nil` (dynamic) size, so `dynamic?` recomputed the
whole subtree on every call, and `Abi::Encoder#tuple` calls `dynamic?` several
times per component. An explicit `@size_done` flag fixes it without changing
behavior. A type with a dynamic member went from 3.50 to 0.17 µs/op in `#size`
and 3.22 to 0.23 µs/op in `dynamic?`.

### P2-1 `Rlp::Encoder` single-pass encoding

**Design note.** `Rlp.encode` used to call `Sedes.infer(obj)` and then serialize
again per element. For the shapes this library actually encodes — integers,
strings, arrays, nested arrays — `infer` builds a `List` sedes per nesting
level and runs two `respond_to?` checks per element, all to reproduce a shape
the encoder can dispatch on directly.

The new `perform` dispatches on `instance_of?`:

- `Integer` → minimal big-endian bytes (negative raises the same `TypeError`
  the old path did);
- `String` → UTF-8-to-bytes primitive;
- `Array` → `encode_list`, which recurses with the same three-way dispatch;
- a class with a registered sedes → the original `Sedes.infer` path;
- anything else → the original `Sedes.infer` path, so error classes and
  messages are unchanged.

Two deliberate non-changes:

- **No `Rlp::Data` pass-through inside lists.** A `Rlp::Data` at top level or
  nested in an array raised `TypeError` from `Sedes.infer` before and still
  does; the single-pass encoder routes it to the generic path on purpose. A
  pass-through would have been a behavior change nobody asked for.
- **No new sedes fast path for transactions.** Precomputing a fixed sedes per
  transaction type was considered and rejected: it would duplicate shape
  knowledge that the transaction classes already encode, and the measured
  win (x4.86 on the nested payload) came from the one-pass dispatch alone.

Verified equal against the old implementation on integers, strings (including
UTF-8 and a `\xff` byte), empty and nested arrays, long lists crossing the
55-byte prefix boundary, `Set`s and `Range`s, frozen arrays, and the error
cases (nil, symbol, negative int, `Rlp::Data`, both top-level and nested).
Output encoding is `ASCII-8BIT` in every case, same as before.
`spec/eth/rlp_spec.rb` and `spec/eth/rlp/` pass.

### P2-2 `Key` context — deliberate security decision

`Key#initialize` built
`Secp256k1::Context.new context_randomization_bytes: SecureRandom.random_bytes(32)`
per instance, even when `priv:` was supplied; `Key#sign` and
`Signature.recover` built a plain context per call.

**The decision (required by the plan): randomization is kept, but built once.**
A `Secp256k1::Context` is thread-safe, its construction is the expensive part
(47.3 vs 4.2 µs for plain in the post-change run), and randomization is the
side-channel hardening measure. So `Key.context` is a lazily created,
process-wide **randomized** context, used by `Key#initialize`, `Key#sign`, and
`Signature.recover`. No `create_unrandomized` was introduced.

Two independent effects are measured:

1. **The per-instance randomized context is gone.** `Key.new(priv:)` dropped
   from 104.3 to 65.4 µs/op in the suite run and 112.0 → 29.8 µs/op in the
   paired probe; `Key.new` (random key pair) went from 67.8 to 26.8 µs/op (the
   first call in a process still pays the one-time context).
2. **The discarded key pair is gone.** `Key#initialize` used to call
   `ctx.generate_key_pair` unconditionally and then throw it away when `priv:`
   was given. It now only generates a key pair when no private key is supplied
   (verified with a counting stub: zero calls for `Key.new(priv:)`).

`Key#sign` and `Signature.recover` were upgraded from an *unrandomized* context
per call to the shared *randomized* one, i.e. slightly stronger than before at
about the same cost. A paired, interleaved probe (15 pairs, alternating order)
of `sign_recoverable` on the shared randomized context versus a plain one gave
a median ratio of 0.95 with mixed signs per pair (min 0.785, max 1.214), so
randomization itself is indistinguishable from the noise on this machine and
this is not a performance regression. The interleaved old-vs-new probe agrees
that there is no regression either: `Key#sign` on a prebuilt key came out at
x1.15 median with mixed signs and `Signature.recover` at x1.14 with mixed
signs. Both now skip a per-call plain context, but that construction
(~4 µs) is too small next to the signing and recovery work to clear the noise
band on this machine, so those two are reported as neutral, not as a claimed
speedup.

## Not an optimization: do not cache `Digest::Keccak` instances

`Util.keccak256` allocates `Digest::Keccak.new(256)` per call, and reusing an
instance looks like an obvious win. It is wrong. Measured on the installed
`keccak` gem:

- the first digest on an instance matches a fresh instance;
- every later digest on the same instance differs;
- `reset` does not restore correctness;
- `hexdigest` on a used instance differs from a fresh one;
- the class method `Digest::Keccak.digest(str, 256)` is repeatable and correct,
  but not faster than `new(256).digest`.

`bench_util.rb` keeps a `reused Digest::Keccak instance (UNSAFE, cost only)`
case and asserts at startup that the reuse really is unsafe, so this conclusion
cannot rot silently.

## Non-CPU costs (out of scope)

These were not addressed and are listed so they are not mistaken for CPU
regressions:

- `Client#wait_for_tx` (`lib/eth/client.rb:422`) polls every 0.1s with no
  backoff and no batched receipt lookup.
- `Client#send_command` has no JSON-RPC batch interface. For block scanning the
  request count dominates, not the codec.
- 48 of 49 files under `lib/` lack `# frozen_string_literal: true`; only
  `lib/eth/bls.rb` has it. Adding it library-wide is a mechanical change but
  needs a full spec run, because several methods rely on mutating string
  literals.

## Plan and status

Each stage was independently mergeable and independently revertible.

### Stage 0 — measurement (done)

`benchmark/` with three suites, `rake bench`, `rake bench:compare`, guards that
abort on a wrong fixture or a divergent candidate.

### Stage 1 — P0 (done)

| Item | File | Risk resolved |
| --- | --- | --- |
| P0-1 address branch | `lib/eth/abi/decoder.rb` | equivalence checked; wrong-size words keep the original error |
| P0-2 `checksummed` | `lib/eth/address.rb` | EIP-55 vectors byte-identical, guarded in the suite |
| P0-3 `Type.parse` cache | `lib/eth/abi/type.rb` | tuple `components` never cached; decode gain established by a paired probe first |

### Stage 2 — P1 (done)

| Item | File | Risk resolved |
| --- | --- | --- |
| P1-1 `zpad_int` | `lib/eth/util.rb` | boundaries checked |
| P1-3 `size` memoization | `lib/eth/abi/type.rb` | behaviour-preserving |
| P1-2 `hex?` / `prefixed?` | `lib/eth/util.rb` | **API change**, all call sites boolean-only, CHANGELOG entry added |

### Stage 3 — P2 (done)

P2-1 has the design note above; P2-2 has the deliberate-decision record above.

### Out of scope

CI benchmark gates. The measured run-to-run noise on this platform (up to 2.3x
for identical code) makes a threshold gate unreliable, and GitHub runners are
noisier still. Benchmarks stay local.

## Running the specs after a change

The suites exercise the codec and transaction paths directly and need no node.
The full spec suite does:

```shell
git submodule update --init --recursive
geth --dev --http --ws --ipcpath /tmp/geth.ipc &
bundle exec rspec
```

In this checkout `bundle exec` was unavailable (a user-global bundler `path`
setting plus a failing native build of `psych`), so the globally installed
`rspec` was run directly. Without `geth`, the client/contract/solidity/ENS
suites cannot run; without `solc`, `spec/eth/solidity_spec.rb`,
`spec/eth/contract_spec.rb`, and `spec/eth/contract/{event,initializer}_spec.rb`
fail with `SystemCallError: Unable to find the solc compiler path!` (including
`spec/eth/contract_spec.rb:26`, which only looks like an address test because
the `let` block compiles a contract). Those are environment failures, not
regressions.

## Verified, unverified, and not done

- **Verified by measurement:** every before/after number in the tables above,
  plus the paired interleaved old-vs-new probe; the P0-1/P0-2/P1-1 equivalence
  probes; the `Digest::Keccak` failure modes; the single-pass encoder equal to
  `Sedes.infer` on the shapes listed in P2-1; `Key#initialize` making zero
  `generate_key_pair` calls when `priv:` is supplied; the randomized context
  being neither faster nor slower than a plain one beyond the noise band.
- **Specs run:** the non-`geth`/non-`solc` subset of `spec/eth` — every
  `*_spec.rb` plus `abi/`, `key/`, `rlp/`, `tx/`, `contract/{error,function,
  function_input,function_output}_spec.rb`, and `ens/coin_type_spec.rb` —
  is green: **391 examples, 0 failures**. Three of those are new and cover the
  cache and the decode pass-through (two in `spec/eth/abi/type_spec.rb`, one in
  `spec/eth/abi_spec.rb`). `rufo --check ./lib ./spec ./benchmark` exits 0.
- **Unverified:** a real (non-synthetic) workload; the effect of
  `frozen_string_literal` on the encoder paths.
- **Not done:** no `geth`/`solc`-dependent suite was run here; no CI
  benchmark gate; the intentionally un-frozen cache remains a documented
  aliasing caveat.
