# GitHub issue 清单（草稿，未创建）

按 stage 拆分。每条可直接作为 issue 正文，标题用「主语 + 动作 + 结果」。
创建前需你确认：仓库 `q9f/eth.rb`、是否挂 milestone、是否带 `performance` 标签。

---

## Stage 1（P0，无 API 变化）

### 1. `Abi::Decoder` address 分支省掉两次 keccak

标题：`Abi::Decoder address 分支每个地址多算两次 keccak，改直出小写 hex`

正文要点：
- 现状：`lib/eth/abi/decoder.rb:137` 用
  `Address.new(Util.bin_to_hex data[12..-1]).to_s.downcase`。`Address.new`
  校验、`to_s` 再算一遍 EIP-55 checksum，一个地址两次 keccak + 两次 40
  字符正则，而输出只是小写 42 字符 hex，与 checksum 无关。
- 改法：`Util.prefix_hex(Util.bin_to_hex(data[12..-1]))`。
- 等价性：2000 个随机地址 0 差异。
- 基准：`rake bench:run[abi]` 的
  `Decoder.type address (current)` 与
  `Decoder.type address (floor: prefix_hex+bin_to_hex)` 两例之差即收益。
- 验收：`bundle exec rspec` 绿；`rake bench:compare` 中该例快于采样噪声带。

### 2. `Address#checksummed` 去掉 40 次单字符正则

标题：`Address#checksummed 逐字符跑 40 次正则，改 getbyte 单遍比较`

正文要点：
- 现状：`lib/eth/address.rb:67` 构 `unprefixed.chars.zip(checksum.chars)`
  并对每字符 `check.match(/[0-7]/)`；`to_s` 是它的别名，
  `Tx.sanitize_address` 也会走到。
- 改法：`getbyte` 比值 + 单遍 while。
- 等价性：4 个 EIP-55 参考向量 + fixture 地址逐字节相同。
  `benchmark/bench_util.rb` 启动时有 guard，两实现一旦分歧即 abort。
- 基准：`rake bench:run[util]` 的 `Address#to_s (current)` 与
  `Address#to_s (floor: getbyte loop)`。

### 3. `Abi::Type.parse` 加类型串缓存（decode 路径收益未判定）

标题：`Abi.encode/decode 每次全量重解析类型串，加 Type.parse 缓存（decode 收益需先重测）`

正文要点：
- 现状：`lib/eth/abi.rb:50` 与 `:104` 每次调用都 `types.map { Type.parse }`；
  `lib/eth/contract/function.rb:62` 每次 `encode_call` 重建类型列表。
- 可行性：`Type` 构造后不可变，`nested_sub` 已自带记忆化。
- **限制**：`parse` 还接受 `components` 参数，tuple 类型不能只按类型串缓存，
  需把 components 一并纳入 key 或直接跳过 tuple。
- **实测**：7 类型 `Abi.encode` 预解析约快 2 倍（spread 1.67，方向可信）；
  同样 payload 的 `Abi.decode` 测得 1.2x，但 spread 4.61 大于效应本身，
  **该次采样无法分辨真假，既不能宣称 decode 提速、也不能宣称没有收益。**
- **动手前置条件**：先把 `Abi.decode` 那组对照跑到 spread 低于预期收益，
  再决定是否值得为 decode 路径加缓存。基准用例已就位：
  `rake bench:run[abi]` 的 `(type strings)` 与 `(pre-parsed)` 两组。
- 未验证：真实负载下（非合成 case）是否仍有可观收益。

---

## Stage 2（P1，含一处 API 变化）

### 4. `Util.zpad_int` 直写 32 字节字

标题：`Util.zpad_int 经 RLP sedes 绕两次正则，改 pack 直出`

正文要点：
- 现状链路：`lib/eth/util.rb:247` →
  `serialize_int_to_big_endian` → `hex?`（正则）→
  `Rlp::Sedes::BigEndianInt#serialize` → `int_to_big_endian` →
  `hex_to_bin`（又一次 `hex?`）。
- 改法：`[num.to_s(16)].pack("H*")` + 零填充。
- 等价性：`0`、小值、`2**256 - 1` 三种已验。

### 5. `Type#size` 记忆化对动态类型失效

标题：`Type#size 用 `||=` 记忆化，动态类型 nil 不缓存致 dynamic? 每次重算`

正文要点：
- 现状：`lib/eth/abi/type.rb:149` `@size ||= s`，动态类型 `size` 为 nil，
  永不缓存；`Abi::Encoder#tuple` 对每个 component 反复调 `dynamic?`。
- 改法：加独立 `@size_done` 标志。
- 行为不变，无 API 影响。

### 6. `Util.hex?` / `prefixed?` 改 `match?`（API 变化，单独 PR）

标题：`Util.hex?/prefixed? 每次分配 MatchData，改 match?（返回类型 Boolean，API 变更）`

正文要点：
- 现状：全库 13 处调用点（abi / tx / key / signature / rlp / client /
  address / eip712）。`hex?` 每次分配 MatchData；
  `remove_hex_prefix` 又重跑一次 `prefixed?`。
- 改法：`match?` + `start_with?`。
- **API 变更**：`hex?` 返回值由 `MatchData | nil` 变为 `true | false`。
  `spec/eth/util_spec.rb` 只断言 `be_truthy`/`be_falsy`，仍绿，但这是公开
  API 变化，须进 CHANGELOG 并在 release note 说明。
- 建议单独 PR，不与 Stage 1 混。

---

## Stage 3（P2，需独立设计）

### 7. `Rlp::Sedes.infer` 逐层重建 List

标题：`Rlp::Sedes.infer 每层递归新建 List 并做双重 respond_to?，占 Rlp.encode 大头`

正文要点：
- 归因数据见 `rake bench:run[rlp_key_tx]` 的
  `Rlp.encode nested payload (full)` / `Sedes.infer only` /
  `infer + serialize` / `encode_raw on pre-serialized` 四例。
- 交易字段形状固定，可预置 sedes；但这是递归路径重构，需独立设计说明。

### 8. `Key` 每次实例化都建随机化 secp256k1 context（需安全决策）

标题：`Key#initialize 即使私钥已知也建随机化 context（安全权衡，非纯性能项）`

正文要点：
- `lib/eth/key.rb:46` 无条件
  `Secp256k1::Context.new context_randomization_bytes: SecureRandom.random_bytes(32)`。
- 基准：`Secp256k1::Context.new (plain)` 与
  `Secp256k1::Context.new randomized` 两例之差。
- **随机化是侧信道加固措施，去掉属安全决策，不是性能决策。**
  本条只登记实测差距与权衡，不建议在无明确决策时改动。

---

## 不建议立项

### 缓存 `Digest::Keccak` 实例

不建 issue。实测 `keccak` gem 的实例无状态假设不成立：首次 digest 正确，
后续每次都不同，`reset` 无法恢复，`hexdigest` 复用同样错。类方法
`Digest::Keccak.digest(str, 256)` 可重复且正确，但不比 `new(256).digest` 快。
`benchmark/bench_util.rb` 保留 `UNSAFE` 用例并在启动时断言复用确实不安全，
防止该结论随 gem 升级悄悄失效。

---

## 建议标签与 milestone

- 标签：`performance`；第 6 条加 `breaking-change`；第 8 条加 `security`。
- milestone：按 Stage 1 / Stage 2 / Stage 3 各建一个，或统一挂到下一个
  minor 版本。需你确认版本策略。
