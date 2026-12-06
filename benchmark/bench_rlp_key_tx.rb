# frozen_string_literal: true
# -*- encoding : ascii-8bit -*-

# Micro-benchmarks for the RLP codec, key handling, and transaction encoding.
#
# Covers the hotspots measured in docs/PERFORMANCE.md:
# - P2-1 `Rlp::Sedes.infer` rebuilding a `List` per nesting level
# - P2-2 `Key` constructing a randomized `Secp256k1::Context` per instance
# - the transaction encode/decode round trip, which is where the RLP and
#   address costs compound in practice
#
# Rule: nothing is constructed inside a `run` lambda except the operation
# under test. All fixture objects are built once below.

require_relative "support/harness"

EthBench.load_library!
require "securerandom"

# ---------------------------------------------------------------- fixtures

RLP_PAYLOAD = [1, 2, [3, 4], EthBench.bytes(20, 1)].freeze
RLP_ENCODED = Eth::Rlp.encode(RLP_PAYLOAD).freeze
RLP_SERIALIZED = Eth::Rlp::Sedes.infer(RLP_PAYLOAD).serialize(RLP_PAYLOAD).freeze
RLP_DEEP = [[[1, 2], [3, 4]], [[5, 6], [7, 8]]].freeze
RLP_DEEP_ENCODED = Eth::Rlp.encode(RLP_DEEP).freeze
RLP_INFERRED = Eth::Rlp::Sedes.infer(RLP_PAYLOAD)
BIG_INT = 2 ** 200
RLP_INT_PAYLOAD = [BIG_INT, 1, 0].freeze
RLP_INT_ENCODED = Eth::Rlp.encode(RLP_INT_PAYLOAD).freeze

KEY = Eth::Key.new
KEY_BLOB = Eth::Util.keccak256("benchmark").freeze
KEY_SIGNATURE = KEY.sign(KEY_BLOB)
RANDOM_BYTES_32 = SecureRandom.random_bytes(32).freeze

TX_PARAMS = {
  chain_id: 1,
  nonce: 0,
  priority_fee: 1_000_000_000,
  max_gas_fee: 2_000_000_000,
  gas_limit: 21_000,
  to: "0x#{EthBench.hex(20, 2)}",
  value: 1,
  data: "0x",
}.freeze
TX_UNSIGNED = Eth::Tx.new(**TX_PARAMS)
TX_SIGNED = Eth::Tx.new(**TX_PARAMS)
TX_SIGNED.sign(KEY)
# `Tx#sign` RETURNS the transaction hash string and mutates the receiver.
# Chaining `.hex` onto that return value calls String#hex and yields an
# Integer, which `Tx.decode` then feeds to `Util.prefixed?` and raises
# NoMethodError. The raw payload only comes from the tx object itself.
TX_RAW_HEX = TX_SIGNED.hex.freeze
TX_HASH = TX_SIGNED.hash.freeze

# Access list in the shape `Tx.estimate_intrinsic_gas` actually supports:
# an array of `[address, [storage_keys]]` pairs, matching
# spec/eth/tx/eip2930_spec.rb. A Hash-of-symbols form is NOT accepted: the
# gas estimator calls `entry.last`, which on a Hash returns the last value
# and then fails on `.each` of a String.
#
# Deliberately NOT frozen: `Tx.sanitize_list` rewrites the array in place
# (`list[index] = sanitize_list value`), so a frozen access list raises
# FrozenError inside `Tx.new`.
ACCESS_LIST = [
  [EthBench.hex(20, 3), [EthBench.hex(32, 4), EthBench.hex(32, 8)]],
  [EthBench.hex(20, 9), []],
]
TX_2930_PARAMS = {
  chain_id: 1, nonce: 1, gas_price: 1_000_000_000, gas_limit: 100_000,
  to: "0x#{EthBench.hex(20, 5)}", value: 0, data: "0x", access_list: ACCESS_LIST,
}.freeze

# Calldata fixtures for the intrinsic-gas cases: a realistic mix of zero and
# non-zero bytes, since EIP-2028 prices them differently.
TX_CALLDATA_1KB = EthBench.bytes(1024, 6).freeze
BIN32_PROBE = EthBench.bytes(32, 7).freeze

# ------------------------------------------------------------------- cases

CASES = {
  "rlp.encode" => [
    # P2-1: `encode` runs `Sedes.infer` then serializes element by element;
    # only the trailing `encode_raw` pass is cheap. The split cases below
    # attribute the cost.
    { label: "Rlp.encode nested payload (full)", n: 8000,
      run: -> { Eth::Rlp.encode(RLP_PAYLOAD) } },
    { label: "Rlp::Sedes.infer only", n: 30000,
      run: -> { Eth::Rlp::Sedes.infer(RLP_PAYLOAD) } },
    { label: "Rlp::Sedes.infer + serialize", n: 10000,
      run: -> { Eth::Rlp::Sedes.infer(RLP_PAYLOAD).serialize(RLP_PAYLOAD) } },
    { label: "Rlp::Encoder.encode_raw on pre-serialized", n: 30000,
      run: -> { Eth::Rlp::Encoder.send(:encode_raw, RLP_SERIALIZED) } },
    { label: "Rlp.encode deeply nested lists", n: 4000,
      run: -> { Eth::Rlp.encode(RLP_DEEP) } },
    { label: "Rlp.encode big-int payload", n: 12000,
      run: -> { Eth::Rlp.encode(RLP_INT_PAYLOAD) } },
  ],
  "rlp.decode" => [
    { label: "Rlp.decode nested payload", n: 40000,
      run: -> { Eth::Rlp.decode(RLP_ENCODED) } },
    { label: "Rlp.decode deeply nested lists", n: 20000,
      run: -> { Eth::Rlp.decode(RLP_DEEP_ENCODED) } },
    { label: "Rlp.decode big-int payload", n: 40000,
      run: -> { Eth::Rlp.decode(RLP_INT_ENCODED) } },
    { label: "Rlp::Sedes.big_endian_int.deserialize 32B", n: 200000,
      run: -> { Eth::Rlp::Sedes.big_endian_int.deserialize(BIN32_PROBE) } },
  ],
  "key" => [
    # P2-2: `Key#initialize` builds a randomized context, which costs far
    # more than a plain context. `Key#sign` and `Signature.recover` each
    # build another plain context per call.
    { label: "Secp256k1::Context.new (plain)", n: 60000,
      run: -> { Secp256k1::Context.new } },
    { label: "Secp256k1::Context.new randomized (as in Key#initialize)", n: 6000,
      run: -> { Secp256k1::Context.new(context_randomization_bytes: RANDOM_BYTES_32) } },
    { label: "Key.new (random key pair)", n: 1200, warmup: 200,
      run: -> { Eth::Key.new } },
    { label: "Key.new(priv:) from known key", n: 1000, warmup: 200,
      run: -> { Eth::Key.new(priv: KEY.private_hex) } },
    { label: "Key#sign", n: 3000, warmup: 500,
      run: -> { KEY.sign(KEY_BLOB) } },
    { label: "Signature.recover", n: 2000, warmup: 500,
      run: -> { Eth::Signature.recover(KEY_BLOB, KEY_SIGNATURE) } },
    { label: "Key#address", n: 5000, warmup: 500,
      run: -> { KEY.address } },
  ],
  "tx" => [
    { label: "Tx.new EIP-1559", n: 2500,
      run: -> { Eth::Tx.new(**TX_PARAMS) } },
    { label: "Tx.new EIP-2930 with access list", n: 2500,
      run: -> { Eth::Tx.new(**TX_2930_PARAMS) } },
    { label: "Tx#sign", n: 800, warmup: 200,
      run: -> { Eth::Tx.new(**TX_PARAMS).sign(KEY) } },
    { label: "Tx#hex (signed)", n: 2500,
      run: -> { TX_SIGNED.hex } },
    { label: "Tx.decode(raw hex)", n: 600, warmup: 200,
      run: -> { Eth::Tx.decode(TX_RAW_HEX) } },
    { label: "Tx.estimate_intrinsic_gas empty data", n: 400000,
      run: -> { Eth::Tx.estimate_intrinsic_gas } },
    { label: "Tx.estimate_intrinsic_gas 1KB data", n: 120000,
      run: -> { Eth::Tx.estimate_intrinsic_gas(TX_CALLDATA_1KB) } },
    { label: "Tx.sanitize_address", n: 5000,
      run: -> { Eth::Tx.sanitize_address(TX_PARAMS[:to]) } },
  ],
}

# Guard: `Tx.decode` must round-trip the signed transaction we just built,
# otherwise the decode case is measuring an error path rather than a decode.
decoded = Eth::Tx.decode(TX_RAW_HEX)
raise "Tx.decode did not round-trip the fixture" unless decoded.hex == TX_RAW_HEX

EthBench.run("rlp_key_tx", CASES)
