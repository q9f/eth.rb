# frozen_string_literal: true
# -*- encoding : ascii-8bit -*-

# Micro-benchmarks for the ABI codec: encode, decode, and type parsing.
#
# Covers the hotspots from docs/PERFORMANCE.md, all of which are implemented
# as of that document's "implemented" status:
# - P0-1 `Abi::Decoder` address branch (double keccak per decoded address)
# - P0-3 `Abi::Type.parse` re-parsing the same type strings on every call
# - P1-3 `Abi::Type#size` memoization failing for dynamic types
#
# Because P0-3 is implemented, `Type.parse` cases now measure the cache hit.
# The uncached parser is kept reachable through `Type.allocate.send(:parse, …)`
# and is measured as a separate case, so both sides of the cache remain
# visible instead of the change silently turning one case into the other.
#
# Rule: nothing is constructed inside a `run` lambda except the operation
# under test. All fixture strings are built once below.

require_relative "support/harness"

EthBench.load_library!

# ---------------------------------------------------------------- fixtures

ADDR_A = "0x#{EthBench.hex(20, 1)}".freeze
ADDR_B = "0x#{EthBench.hex(20, 3)}".freeze
ADDR_C = "0x#{EthBench.hex(20, 5)}".freeze
ADDR_D = "0x#{EthBench.hex(20, 6)}".freeze
HASH32 = "0x#{EthBench.hex(32, 2)}".freeze

TYPES = [
  "uint256", "address", "bool", "bytes32",
  "string", "uint256[3]", "(uint256,address)",
].freeze
ARGS = [
  12_345_678_901_234_567_890, ADDR_A, true, HASH32,
  "hello world", [1, 2, 3], [7, ADDR_B],
].freeze

# Pre-parsed and pre-encoded so the encode/decode cases measure only the
# codec, and so the parse-cache floor case has something to look up.
#
# `Eth::Abi::Type` instances are deliberately NOT frozen: `#size` memoizes
# into `@size` and `#nested_sub` into `@nested_sub`, so freezing a parsed
# type raises FrozenError on first use. Only the string fixtures are frozen.
PARSED = TYPES.map { |t| Eth::Abi::Type.parse(t) }
PARSED_CACHE = TYPES.to_h { |t| [t, Eth::Abi::Type.parse(t)] }.freeze
ENCODED = Eth::Abi.encode(TYPES, ARGS).freeze

UINT_ONLY = ["uint256"].freeze
UINT_ARG = [42].freeze
UINT_ENCODED = Eth::Abi.encode(UINT_ONLY, UINT_ARG).freeze
UINT_WORD = UINT_ENCODED[0, 32].freeze

ADDRESS_TYPE = Eth::Abi::Type.parse("address")
ADDRESS_WORD = ("\x00" * 12 + EthBench.bytes(20, 4)).freeze

STRING_TYPE = Eth::Abi::Type.parse("string")
STRING_ENCODED = Eth::Abi.encode(["string"], ["hello world"]).freeze
# `Abi.decode` hands `Decoder.type` the tail only; the full `Abi.encode`
# output carries a leading head-offset word, and the string branch rejects a
# payload that is not exactly `ceil32(length)` bytes.
STRING_TAIL = STRING_ENCODED[32..-1].freeze

DYN_TUPLE_TYPE = "(uint256,address,string)".freeze
DYN_TUPLE_PARSED = Eth::Abi::Type.parse(DYN_TUPLE_TYPE)
DYN_TUPLE_ARGS = [1, ADDR_C, "hi"].freeze
DYN_TUPLE_PAYLOAD = Eth::Abi.encode([DYN_TUPLE_TYPE], [DYN_TUPLE_ARGS]).freeze

STATIC_TUPLE_TYPE = "(uint256,address)".freeze
STATIC_TUPLE_PARSED = Eth::Abi::Type.parse(STATIC_TUPLE_TYPE)
STATIC_TUPLE_ARGS = [1, ADDR_D].freeze
STATIC_TUPLE_PAYLOAD = Eth::Abi.encode([STATIC_TUPLE_TYPE], [STATIC_TUPLE_ARGS]).freeze

DYN_MEMBER_TUPLE = Eth::Abi::Type.parse("(uint256,string,uint256[2])")

# ------------------------------------------------------------------- cases

CASES = {
  "abi.encode" => [
    { label: "Abi.encode 7 mixed (type strings)", n: 2000,
      run: -> { Eth::Abi.encode(TYPES, ARGS) } },
    { label: "Abi.encode 7 mixed (pre-parsed)", n: 3000,
      run: -> { Eth::Abi.encode(PARSED, ARGS) } },
    { label: "Abi.encode single uint256", n: 20000,
      run: -> { Eth::Abi.encode(UINT_ONLY, UINT_ARG) } },
    { label: "Abi.encode dynamic tuple", n: 3000,
      run: -> { Eth::Abi.encode([DYN_TUPLE_TYPE], [DYN_TUPLE_ARGS]) } },
    { label: "Abi.encode static tuple", n: 5000,
      run: -> { Eth::Abi.encode([STATIC_TUPLE_TYPE], [STATIC_TUPLE_ARGS]) } },
  ],
  "abi.decode" => [
    { label: "Abi.decode 7 mixed (type strings)", n: 1200,
      run: -> { Eth::Abi.decode(TYPES, ENCODED) } },
    { label: "Abi.decode 7 mixed (pre-parsed)", n: 1500,
      run: -> { Eth::Abi.decode(PARSED, ENCODED) } },
    { label: "Abi.decode single uint256", n: 20000,
      run: -> { Eth::Abi.decode(UINT_ONLY, UINT_ENCODED) } },
    { label: "Abi.decode dynamic tuple", n: 2000,
      run: -> { Eth::Abi.decode([DYN_TUPLE_TYPE], DYN_TUPLE_PAYLOAD) } },
    { label: "Abi.decode static tuple", n: 2000,
      run: -> { Eth::Abi.decode([STATIC_TUPLE_TYPE], STATIC_TUPLE_PAYLOAD) } },
  ],
  "abi.decoder branch" => [
    # P0-1: the address branch used to cost two keccak rounds plus two
    # 40-character regex scans per address; now it builds the hex directly,
    # so this case and its floor case below should be about equal. The floor
    # is kept as the equivalence reference for the direct construction.
    { label: "Decoder.type address (current)", n: 4000,
      run: -> { Eth::Abi::Decoder.type(ADDRESS_TYPE, ADDRESS_WORD) } },
    { label: "Decoder.type address (floor: prefix_hex+bin_to_hex)", n: 100000,
      run: -> { Eth::Util.prefix_hex(Eth::Util.bin_to_hex(ADDRESS_WORD[12..-1])) } },
    { label: "Decoder.type uint256", n: 50000,
      run: -> { Eth::Abi::Decoder.type(PARSED[0], UINT_WORD) } },
    { label: "Decoder.type string", n: 50000,
      run: -> { Eth::Abi::Decoder.type(STRING_TYPE, STRING_TAIL) } },
  ],
  "abi.type parse" => [
    # P0-3: `Type.parse` is cached by type string. The plain cases below
    # therefore measure the cache hit. The `uncached` cases call the private
    # parser directly on a bare object, which is what a cache miss (or the
    # pre-P0-3 code) pays; on a tuple the nested components still go through
    # the cache, so that one isolates the outer parse only.
    { label: "Type.parse uint256 (cached)", n: 40000,
      run: -> { Eth::Abi::Type.parse("uint256") } },
    { label: "Type.parse address (cached)", n: 40000,
      run: -> { Eth::Abi::Type.parse("address") } },
    { label: "Type.parse string (cached)", n: 40000,
      run: -> { Eth::Abi::Type.parse("string") } },
    { label: "Type.parse uint256[3] (cached)", n: 25000,
      run: -> { Eth::Abi::Type.parse("uint256[3]") } },
    { label: "Type.parse inline tuple (cached)", n: 5000,
      run: -> { Eth::Abi::Type.parse("(uint256,address,bytes32[])") } },
    { label: "Type.parse uint256 (uncached parser)", n: 40000,
      run: -> { Eth::Abi::Type.allocate.send(:parse, "uint256") } },
    { label: "Type.parse inline tuple (uncached parser)", n: 5000,
      run: -> { Eth::Abi::Type.allocate.send(:parse, "(uint256,address,bytes32[])") } },
    { label: "Type.parse cache-hit floor (hash lookup)", n: 300000,
      run: -> { PARSED_CACHE["uint256"] } },
  ],
  "abi.type size" => [
    # P1-3: `size` is `@size ||= s`, so a nil (dynamic) size never caches
    # and `dynamic?` recomputes the whole subtree on every call.
    { label: "Type#dynamic? static uint256", n: 300000,
      run: -> { PARSED[0].dynamic? } },
    { label: "Type#dynamic? dynamic string", n: 300000,
      run: -> { STRING_TYPE.dynamic? } },
    { label: "Type#dynamic? static tuple", n: 60000,
      run: -> { STATIC_TUPLE_PARSED.dynamic? } },
    { label: "Type#dynamic? tuple with dynamic member", n: 100000,
      run: -> { DYN_MEMBER_TUPLE.dynamic? } },
    { label: "Type#size tuple with dynamic member (nil not cached)", n: 100000,
      run: -> { DYN_MEMBER_TUPLE.size } },
  ],
}

EthBench.run("abi", CASES)
