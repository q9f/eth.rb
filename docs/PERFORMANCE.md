# Performance

Status: proposal. No `lib/` code has been changed yet; everything below is a
measured baseline plus a staged plan. The corresponding GitHub issue list is in
[PERFORMANCE_ISSUES.md](./PERFORMANCE_ISSUES.md) (draft, not yet filed).

Every number in this document was produced by `rake bench` on the checkout it
ships with, and every claim can be re-measured. See [benchmark/README.md](../benchmark/README.md)
for how to run the suites and how to read the numbers.

## Baseline

Measured on Windows, Ruby 4.0.6, `eth` 0.5.19, single process, single thread.
The suites take the median of 5 independent samples per case.

**Absolute values are machine-specific.** Only ratios between cases in one run
compare across machines. Two runs of identical code on this platform differed
by 1.03x to 2.31x across 25 cases (20 of them over 30%), which is why the
suites sample repeatedly and `rake bench:compare` marks a ratio as significant
only when it exceeds the sample spread.

对照例（`current` 是当前实现，`floor` 是已验证等价的候选实现，两例之差即可用收益）：

| 项 | 当前 (us/op) | 候选 (us/op) | 倍率 | 采样 spread |
|---|---:|---:|---:|---|
| P0-1 `Decoder.type address` | 63.28 | 2.36 | **26.8x** | x1.83 |
| P0-2 `Address#to_s` | 57.54 | 17.27 | **3.3x** | x1.43 |
| P1-1 `Util.zpad_int` small | 8.48 | 1.40 | **6.0x** | x1.72 |
| P1-2 `Util.hex?` binary 32B | 1.46 | 0.37 | **4.0x** | x1.45 |
| P1-2 `Util.prefixed?` | 1.00 | 0.22 | **4.6x** | x1.15 |
| P0-3 `Type.parse uint256` vs hash 查表 | 4.90 | 0.19 | 26.2x | x1.81 |
| P0-3 `Type.parse inline tuple` vs hash 查表 | 41.23 | 0.19 | 220.9x | x1.81 |
| P0-3 `Abi.encode 7 mixed` 预解析类型 | 225.13 | 103.06 | 2.2x | x1.67 |
| P0-3 `Abi.decode 7 mixed` 预解析类型 | 569.70 | 473.55 | 1.2x | **x4.61** |
| P2-1 `Rlp.encode` vs 仅 `encode_raw` | 30.05 | 5.03 | 6.0x | x1.18 |
| P2-2 随机化 vs 普通 secp256k1 context | 58.83 | 4.36 | 13.5x | x1.51 |

读表注意：

- `Type.parse ... vs hash 查表` 的倍率是**单次解析对单次查表**的理论上限，
  不是端到端收益。
- **`Abi.decode` 那行的 spread 是 4.61，远超它自己的 1.2x 倍率，所以该行
  不构成任何结论。** 不能据此说"缓存对 decode 没有收益"，只能说本机这次
  采样无法分辨。实施 P0-3 前必须先在 decode 路径上跑出 spread 低于预期
  收益的测量，再判断值不值得做。
- `Rlp.encode` 的 6.0x 是把 sedes 推断与逐元素序列化全部略去后的上限，
  实际能回收多少取决于预置 sedes 能覆盖多少形状。
- 其余各行 spread 均低于倍率，方向可信；绝对值换机器必然不同。

反例（不是优化目标，勿按倍率理解）：复用 `Digest::Keccak` 实例单次约
1.3us 对比新建约 4.3us，看着像 3 倍，但它产出的摘要是错的，见下文。

单点基线（无对照例）：

| 例 | us/op |
|---|---:|
| Abi.encode single uint256 | 13.66 |
| Abi.decode single uint256 | 19.47 |
| Type#dynamic? tuple with dynamic member | 1.91 |
| Type#size tuple with dynamic member (nil not cached) | 1.99 |
| Address.new (full validation) | 6.22 |
| Util.hex_to_bin 32B | 4.57 |
| Util.bin_to_hex 32B | 0.77 |
| Util.serialize_int_to_big_endian small | 5.21 |
| Rlp::Sedes.infer only | 7.16 |
| Rlp.decode nested payload | 7.09 |
| Key#sign | 58.75 |
| Signature.recover | 78.59 |
| Tx.new EIP-1559 | 78.30 |
| Tx.decode(raw hex) | 400.59 |
| Tx.estimate_intrinsic_gas 1KB data | 1.89 |

## Where the time goes

### P0-1 `Abi::Decoder` address branch — two keccak rounds per decoded address

`lib/eth/abi/decoder.rb:137` decodes an address with
`Address.new(Util.bin_to_hex data[12..-1]).to_s.downcase`. `Address.new`
validates and `to_s` re-derives the EIP-55 checksum, so one decoded address
costs two keccak rounds plus two 40-character regex scans — all to produce a
lowercase 42-character string that does not depend on the checksum at all.

Verified equivalent: `Util.prefix_hex(Util.bin_to_hex(data[12..-1]))` matches
the current output on 2000 random addresses with zero differences.

The floor case `Decoder.type address (floor: ...)` in `bench_abi.rb` measures
this replacement, so the gap between the two cases is the available win.

### P0-2 `Address#checksummed` — 40 single-character regex scans

`lib/eth/address.rb:67` builds `unprefixed.chars.zip(checksum.chars)` and runs
`check.match(/[0-7]/)` once per character. `Address#to_s` is an alias, so every
`to_s` pays for it, and `Tx.sanitize_address` calls it too.

Verified equivalent: a `getbyte` comparison with a single pass produces
byte-identical output for the four EIP-55 reference vectors and the fixture
address. The floor case in `bench_util.rb` measures it, and the suite aborts if
the two implementations ever diverge.

### P0-3 `Abi::Type.parse` re-parses every type string on every call

`lib/eth/abi.rb:50` and `:104` map every type through `Type.parse`, and
`lib/eth/contract/function.rb:62` builds the type list per `encode_call`.
A `Type` is immutable after construction — `nested_sub` already memoizes — so
a string-keyed cache is safe, with one caveat: `parse` also accepts a
`components` argument, so tuple types cannot be cached on the type string alone.

**The measured end-to-end benefit is asymmetric and, on decode, unresolved.**
Pre-parsing types made `Abi.encode` of 7 mixed types about 2x faster in the
baseline run. The matching `Abi.decode` comparison measured 1.2x but with a
sample spread of 4.61, which is larger than the effect itself — so that run
cannot distinguish a real gain from noise. This is a measurement limitation,
not evidence that a cache would not help decode.

So before implementing this item, the decode comparison has to be re-run until
its sample spread is below the expected gain. Only then is the cost of a cache
justified. Do not claim a decode speedup, and do not claim its absence either.
The `Abi.decode ... (pre-parsed)` case in `bench_abi.rb` exists to keep that
question answerable.

### P1-1 `Util.zpad_int` — two regex round-trips through the RLP sedes

`lib/eth/util.rb:247` runs
`serialize_int_to_big_endian` → `hex?` (regex) → `Rlp::Sedes::BigEndianInt#serialize`
→ `int_to_big_endian` → `hex_to_bin` (regex again). The 32-byte word can be
written directly with `pack("H*")` plus zero padding.

Verified equivalent for `0`, a small value, and `2**256 - 1`.

### P1-2 `Util.hex?` and `Util.prefixed?` — the most-called helpers in the library

13 call sites across `abi`, `tx`, `key`, `signature`, `rlp`, `client`, `address`
and `eip712`. `hex?` allocates a `MatchData` per call, and
`remove_hex_prefix` re-runs `prefixed?`, so a prefix check costs two regex
matches where one `start_with?` would do.

**This changes the return type.** `hex?` currently returns `MatchData` or `nil`;
`match?` returns `true`/`false`. The specs only assert `be_truthy`/`be_falsy`,
so they keep passing, but it is a public API change and needs a CHANGELOG entry
and a release note. Treat it as a separate PR from the P0 work.

### P1-3 `Type#size` memoization fails for exactly the expensive types

`lib/eth/abi/type.rb:149` memoizes with `@size ||= s`. A dynamic type has
`size == nil`, so `nil` never caches and `dynamic?` recomputes the whole subtree
on every call. `Abi::Encoder#tuple` calls `dynamic?` once per component plus
once per component again in the loop below it, so a tuple pays for the full
recomputation several times over. A separate `@size_done` flag fixes it without
changing behaviour.

### P2-1 `Rlp::Sedes.infer` rebuilds a `List` per nesting level

The `Rlp.encode` split cases in `bench_rlp_key_tx.rb` attribute the cost:
`infer` alone, `infer` plus element-wise `serialize`, and `encode_raw` on an
already-serialized payload. `infer` recurses through `List.new`, which runs two
`respond_to?` checks per element. Transaction encoding has a fixed field shape,
so precomputed sedes are possible, but this is a larger refactor than the P0/P1
items and belongs behind them.

### P2-2 `Key` builds a randomized secp256k1 context per instance

`lib/eth/key.rb:46` constructs
`Secp256k1::Context.new context_randomization_bytes: SecureRandom.random_bytes(32)`
even when the private key is already known. `bench_rlp_key_tx.rb` measures a
plain context against a randomized one. `Key#sign` and `Signature.recover` each
build another plain context per call.

Randomization is a side-channel hardening measure, so removing it is a security
decision, not a performance one. The measured gap is documented so the trade-off
is explicit; do not change it without a deliberate decision.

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

## Non-CPU costs

These are not addressed by the plan below and are listed so they are not
mistaken for CPU regressions:

- `Client#wait_for_tx` (`lib/eth/client.rb:422`) polls every 0.1s with no
  backoff and no batched receipt lookup.
- `Client#send_command` has no JSON-RPC batch interface. For block scanning the
  request count dominates, not the codec.
- 48 of 49 files under `lib/` lack `# frozen_string_literal: true`; only
  `lib/eth/bls.rb` has it. Adding it library-wide is a mechanical change but
  needs a full spec run, because several methods rely on mutating string
  literals.

## Plan

Each stage is independently mergeable and independently revertible. `lib/` is
untouched until a stage starts.

### Stage 0 — measurement (done)

`benchmark/` with three suites, `rake bench`, `rake bench:compare`, guards that
abort on a wrong fixture or a divergent candidate. Baseline table above.

### Stage 1 — P0, pure CPU, no API change

| Item | File | Risk |
| --- | --- | --- |
| P0-1 address branch | `lib/eth/abi/decoder.rb` | low; equivalence checked on 2000 addresses |
| P0-2 `checksummed` | `lib/eth/address.rb` | low; equivalence checked on EIP-55 vectors |
| P0-3 `Type.parse` cache | `lib/eth/abi/type.rb` | medium; tuple `components` must not be cached on the type string alone; encode ~2x, decode **unresolved** (spread 4.61 > effect 1.2x, re-measure first) |

Acceptance: `bundle exec rspec` green, and `rake bench:compare` shows the
address branch and `checksummed` cases faster by more than their sample spread.

### Stage 2 — P1, one API change

| Item | File | Risk |
| --- | --- | --- |
| P1-1 `zpad_int` | `lib/eth/util.rb` | low; three boundary values checked |
| P1-3 `size` memoization | `lib/eth/abi/type.rb` | low; behaviour-preserving |
| P1-2 `hex?` / `prefixed?` | `lib/eth/util.rb` | **API change**; `MatchData` → `Boolean`, needs CHANGELOG and release note |

Ship P1-2 last and on its own, so the return-type change is reviewable in
isolation.

### Stage 3 — P2, larger refactors

`sedes` inference and the `Key` context question. Each needs its own design
note: the first is a refactor of a recursive path, the second is a security
trade-off.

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

## Verified, unverified, and not done

- **Verified by measurement:** every baseline number; the equivalence of the
  P0-1, P0-2 and P1-1 candidates; the `Digest::Keccak` instance-reuse failure
  modes; the `Sedes.infer` cost split; the randomized-versus-plain context gap;
  the fact that type pre-parsing helps encode (~2x); the fact that the decode
  comparison was noise-dominated (spread 4.61 against a 1.2x effect) and so
  says nothing either way.
- **Unverified:** whether a `Type.parse` cache measurably helps the decode path
  or a real workload; the effect of `frozen_string_literal` on the encoder
  paths; whether the P2 items are worth their refactor cost.
- **Not done:** no `lib/` change, no spec run against a modified library, no
  CI integration.
