# GitHub issue 清单（草稿，未创建）

按 stage 拆分。每条可直接作为 issue 正文，标题用「主语 + 动作 + 结果」。
创建前需你确认：仓库 `q9f/eth.rb`、是否挂 milestone、是否带 `performance` 标签。

> **状态：已实现。** 以下 8 条全部落到 `lib/` 并经基准复测，详见
> [PERFORMANCE.md](./PERFORMANCE.md)。本文件保留原始方案与实施结果对照，
> 作为创建 issue 或写 PR 描述时的素材。每条新增「实施结果」小节。

---

## Stage 1（P0，无 API 变化）

### 1. `Abi::Decoder` address 分支省掉两次 keccak

标题：`Abi::Decoder address 分支每个地址多算两次 keccak，改直出小写 hex`

正文要点：
- 现状：`lib/eth/abi/decoder.rb` 用
  `Address.new(Util.bin_to_hex data[12..-1]).to_s.downcase`。`Address.new`
  校验、`to_s` 再算一遍 EIP-55 checksum，一个地址两次 keccak + 两次 40
  字符正则，而输出只是小写 42 字符 hex，与 checksum 无关。
- 改法：`Util.prefix_hex(Util.bin_to_hex(data[12..-1]))`。
- 等价性：2000 个随机地址 0 差异。
- 基准：`benchmark/bench_abi.rb` 的
  `Decoder.type address (current)` 与
  `Decoder.type address (floor: prefix_hex+bin_to_hex)` 两例之差即收益。
- 验收：spec 绿；该例快于采样噪声带。

**实施结果**：62.36 → 1.80 us/op（x34.65，spread x1.83，超过噪声带）。
实现上保留了长度判定：32 字节字直出；其它长度仍走原来的 `Address.new`
路径，因此错误类仍是 `Address::CheckSumError`，未被改成 `DecodingError`。

### 2. `Address#checksummed` 去掉 40 次单字符正则

标题：`Address#checksummed 逐字符跑 40 次正则，改 getbyte 单遍比较`

正文要点：
- 现状：`lib/eth/address.rb` 构 `unprefixed.chars.zip(checksum.chars)`
  并对每字符 `check.match(/[0-7]/)`；`to_s` 是它的别名，
  `Tx.sanitize_address` 也会走到。
- 改法：`getbyte` 比值 + 单遍 while。
- 等价性：4 个 EIP-55 参考向量 + fixture 地址逐字节相同。
  `benchmark/bench_util.rb` 启动时有 guard，两实现一旦分歧即 abort。
- 基准：`benchmark/bench_util.rb` 的 `Address#to_s (current)` 与
  `Address#to_s (floor: getbyte loop)`。

**实施结果**：`Address#to_s` 44.99 → 20.09 us/op（x2.24）；四个 EIP-55 向量
均 x2.2–2.4。`Tx.sanitize_address` 55.06 → 22.97 us/op。floor 用例已与
current 合成同一实现，保留是因为 guard 仍能证明两者逐字节一致。

### 3. `Abi::Type.parse` 加类型串缓存（decode 路径收益未判定）

标题：`Abi.encode/decode 每次全量重解析类型串，加 Type.parse 缓存（decode 收益需先重测）`

正文要点：
- 现状：`lib/eth/abi.rb` 每次调用都 `types.map { Type.parse }`；
  `lib/eth/contract/function.rb` 每次 `encode_call` 重建类型列表。
- 可行性：`Type` 构造后不可变，`nested_sub` 已自带记忆化。
- **限制**：`parse` 还接受 `components` 参数，tuple 类型不能只按类型串缓存，
  需把 components 一并纳入 key 或直接跳过 tuple。
- **实测**：7 类型 `Abi.encode` 预解析约快 2 倍（spread 1.67，方向可信）；
  同样 payload 的 `Abi.decode` 测得 1.2x，但 spread 4.61 大于效应本身，
  **该次采样无法分辨真假，既不能宣称 decode 提速、也不能宣称没有收益。**
- **动手前置条件**：先把 `Abi.decode` 那组对照跑到 spread 低于预期收益，
  再决定是否值得为 decode 路径加缓存。基准用例已就位。
- 未验证：真实负载下（非合成 case）是否仍有可观收益。

**实施结果**：前置条件已满足——配对、交替的 15 样本探针在 decode 用例上
**每一对**都是类型串更慢，中位比 x1.317（319.1 vs 253.1 us），7 次
`Type.parse` 实测 58.09 us/op，与约 66 us 的差值相符。这是成对/符号一致的
证据，不是单次运行的论证。实现要点：

- 删除 `konstructor :parse`，显式写 `self.parse`（原先放在 `class << self`
  的缓存被 gem 的 `method_added` 悄悄覆盖，缓存恒为空）。
- 实例 parser 私有，miss 走 `allocate` + `send`。
- 只缓存 `String` 类型、且 `components`/`component_name` 为空的调用。
- copy-on-write hash + `Mutex`，仅在 miss 时加锁；上限
  `PARSE_CACHE_LIMIT = 1024`，满了就停止缓存而不是淘汰。
- 缓存和其中 `Type` 都**刻意不冻结**：冻结会破坏 `#size`/`#nested_sub`
  记忆化。调用方改动返回对象的 `components` 可污染缓存，已在
  PERFORMANCE.md 中记录为已知取舍。

另把 `Abi.decode` 改成与 `encode` 一致，直接接受 `Type` 实例
（`Type === t ? t : Type.parse(t)`），否则预解析调用方仍会为每次 decode
付出一次 `Type.parse` 复制。

**复测**：缓存命中 0.24 us（未缓存 parser 3.66）；inline tuple 命中 0.35 us
（未缓存 16.76）。`Abi.decode 7 mixed (type strings)` 282.41 → 53.87 us/op。

---

## Stage 2（P1，含一处 API 变化）

### 4. `Util.zpad_int` 直写 32 字节字

标题：`Util.zpad_int 经 RLP sedes 绕两次正则，改 pack 直出`

正文要点：
- 现状链路：`lib/eth/util.rb` →
  `serialize_int_to_big_endian` → `hex?`（正则）→
  `Rlp::Sedes::BigEndianInt#serialize` → `int_to_big_endian` →
  `hex_to_bin`（又一次 `hex?`）。
- 改法：`[num.to_s(16)].pack("H*")` + 零填充。
- 等价性：`0`、小值、`2**256 - 1` 三种已验。

**实施结果**：`zpad_int small` 9.67 → 1.63 us/op（x5.95）；
`serialize_int_to_big_endian small` 3.46 → 0.91（x3.81）。`hex?` 与
`0 <= num <= UINT_MAX` 范围校验保留，越界仍是 `ArgumentError`。

### 5. `Type#size` 记忆化对动态类型失效

标题：`Type#size 用 ||= 记忆化，动态类型 nil 不缓存致 dynamic? 每次重算`

正文要点：
- 现状：`lib/eth/abi/type.rb` `@size ||= s`，动态类型 `size` 为 nil，
  永不缓存；`Abi::Encoder#tuple` 对每个 component 反复调 `dynamic?`。
- 改法：加独立 `@size_done` 标志。
- 行为不变，无 API 影响。

**实施结果**：`Type#size tuple with dynamic member` 3.50 → 0.17 us/op
（x20.92）；`dynamic?` 同类 3.22 → 0.23（x13.88）。

### 6. `Util.hex?` / `prefixed?` 改 `match?`（API 变化，单独 PR）

标题：`Util.hex?/prefixed? 每次分配 MatchData，改 match?（返回类型 Boolean，API 变更）`

正文要点：
- 现状：全库调用点（abi / tx / key / signature / rlp / client /
  address / eip712）。`hex?` 每次分配 MatchData；
  `remove_hex_prefix` 又重跑一次 `prefixed?`。
- 改法：`match?` + `start_with?`。
- **API 变更**：`hex?` 返回值由 `MatchData | nil` 变为 `true | false`。
  `spec/eth/util_spec.rb` 只断言 `be_truthy`/`be_falsy`，仍绿，但这是公开
  API 变化，须进 CHANGELOG 并在 release note 说明。
- 建议单独 PR，不与 Stage 1 混。

**实施结果**：`hex?` 改为单条 `\A(?:0[xX])?[0-9a-fA-F]*\z` + `match?`，
把去前缀合并进同一次匹配；`prefixed?` 改为 `start_with?("0x", "0X")`。
改前对 `lib` 内全部 19 处调用点（`hex?` 17 处、`prefixed?` 2 处）核对，
均为布尔用法。`hex? binary 32B`
1.04 → 0.51 us/op（x2.05）。CHANGELOG 的 Unreleased 已记 API 变更。

---

## Stage 3（P2，需独立设计）

### 7. `Rlp::Sedes.infer` 逐层重建 List

标题：`Rlp::Sedes.infer 每层递归新建 List 并做双重 respond_to?，占 Rlp.encode 大头`

正文要点：
- 归因数据见 `benchmark/bench_rlp_key_tx.rb` 的
  `Rlp.encode nested payload (full)` / `Sedes.infer only` /
  `infer + serialize` / `encode_raw on pre-serialized` 四例。
- 交易字段形状固定，可预置 sedes；但这是递归路径重构，需独立设计说明。

**实施结果**：`Rlp::Encoder.perform` 改为单趟分派：`Integer`/`String`/`Array`
直接编码并可递归；注册了 sedes 的类、以及其它对象仍走原 `Sedes.infer`
路径，错误类与消息不变。`Rlp.encode nested payload` 25.44 → 5.23 us/op
（x4.86）；`deeply nested lists` 53.25 → 13.57（x3.92）。设计说明见
PERFORMANCE.md 的 P2-1 节。

**刻意不做**：
- 不做列表内 `Rlp::Data` 直通——改动前顶层与嵌套的 `Rlp::Data` 都从
  `Sedes.infer` 抛 `TypeError`，现仍如此。
- 不为交易预置固定 sedes——会把交易类已有的形状知识复制一份，而 x4.86 的
  收益已由单趟分派拿到。

### 8. `Key` 每次实例化都建随机化 secp256k1 context（需安全决策）

标题：`Key#initialize 即使私钥已知也建随机化 context（安全权衡，非纯性能项）`

正文要点：
- `lib/eth/key.rb` 无条件
  `Secp256k1::Context.new context_randomization_bytes: SecureRandom.random_bytes(32)`。
- 基准：`Secp256k1::Context.new (plain)` 与
  `Secp256k1::Context.new randomized` 两例之差。
- **随机化是侧信道加固措施，去掉属安全决策，不是性能决策。**
  本条只登记实测差距与权衡，不建议在无明确决策时改动。

**实施结果（已做的安全决策）**：**保留随机化，但只建一次。**
`Secp256k1::Context` 线程安全、构造昂贵（随机化 38.5 vs 普通 3.9 us），
故 `Key.context` 是进程级、惰性创建的**随机化** context，
`Key#initialize`、`Key#sign`、`Signature.recover` 共用。没有引入
`create_unrandomized`。`sign`/`recover` 因此从「每次新建普通 context」变成
「共用随机化 context」，略强于改动前。

另修掉纯浪费：`Key#initialize` 原先无条件 `generate_key_pair` 再丢弃，
现在只在无 `priv:` 时生成（已用计数桩验证 `priv:` 路径 0 次调用）。
`Key.new(priv:)` 104.25 → 65.37 us/op；`Key.new` 67.83 → 26.82。
成对交替探针（15 对）显示共用随机化 context 与普通 context 的签名单次耗时
互有胜负，中位比 0.95（区间 0.785–1.214），随机化本身在本机噪声内不可分辨。

---

## 不建议立项

### 缓存 `Digest::Keccak` 实例

不建 issue。实测 `keccak` gem 的实例无状态假设不成立：首次 digest 正确，
后续每次都不同，`reset` 无法恢复，`hexdigest` 复用同样错。类方法
`Digest::Keccak.digest(str, 256)` 可重复且正确，但不比 `new(256).digest` 快。
`benchmark/bench_util.rb` 保留 `UNSAFE` 用例并在启动时断言复用确实不安全，
防止该结论随 gem 升级悄悄失效。

### 非 CPU 项（本次不做）

- `Client#wait_for_tx` 0.1s 轮询、无退避、无批量回执查询。
- `Client#send_command` 无 JSON-RPC batch；扫块场景瓶颈在请求数。
- 全库 48/49 个文件缺 `# frozen_string_literal: true`，属于另一项机械改造，
  需完整 spec 验证。

---

## 建议标签与 milestone

- 标签：`performance`；第 6 条加 `breaking-change`；第 8 条加 `security`。
- milestone：按 Stage 1 / Stage 2 / Stage 3 各建一个，或统一挂到下一个
  minor 版本。需你确认版本策略。
