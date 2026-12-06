# frozen_string_literal: true
# -*- encoding : ascii-8bit -*-

# Micro-benchmarks for `Eth::Util` and `Eth::Address`.
#
# Covers the hotspots measured in docs/PERFORMANCE.md:
# - P0-2 `Address#checksummed` (40 single-character regex scans per call)
# - P1-1 `Util.zpad_int` (two regex round-trips through the RLP sedes)
# - P1-2 `Util.hex?` / `Util.prefixed?` (MatchData allocation, the most
#   frequently called helpers in the library)
# - a counter-case proving `Digest::Keccak` instances must NOT be reused
#
# Rule: nothing is constructed inside a `run` lambda except the operation
# under test. All fixture strings are built once below.

require_relative "support/harness"

EthBench.load_library!

# ---------------------------------------------------------------- fixtures

BIN32 = EthBench.bytes(32, 1).freeze
HEX64 = EthBench.hex(32, 2).freeze
HEX64_PREFIXED = "0x#{HEX64}".freeze
ADDR_HEX = "0x#{EthBench.hex(20, 3)}".freeze
ADDR_OBJ = Eth::Address.new(ADDR_HEX)
ADDR_BIN20 = EthBench.bytes(20, 4).freeze
SMALL_INT = 1_234_567_890
MAX_UINT = 2 ** 256 - 1
ZERO_INT = 0

# EIP-55 reference vectors from the specification, so the checksum cases
# measure a realistic mix of upper- and lower-case output characters.
EIP55 = [
  "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed",
  "0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359",
  "0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB",
  "0xD1220A0cf47c7B9Be7A2E6BA89F429762e7b9aDb",
].freeze
EIP55_OBJS = EIP55.map { |a| Eth::Address.new(a) }

# Keccak: a fresh instance per call is required, see the counter-case below.
# `REUSED_KECCAK` is primed with one digest at setup so that every timed and
# guarded call is past the instance's first (correct) digest; an unprimed
# instance would make the first measurement look correct and hide the bug.
KECCAK_INPUT = ("a" * 64).freeze
REUSED_KECCAK = Digest::Keccak.new(256)
REUSED_KECCAK.digest(KECCAK_INPUT)

# ------------------------------------------------------------------- cases

CASES = {
  "util.integer" => [
    # P1-1 (implemented): the old path went serialize_int_to_big_endian ->
    # hex? regex -> Rlp::Sedes::BigEndianInt#serialize -> int_to_big_endian ->
    # hex_to_bin (hex? again). The current path packs the word directly; the
    # floor case shows the minimum the same work can cost.
    { label: "Util.zpad_int small (current)", n: 100000,
      run: -> { Eth::Util.zpad_int(SMALL_INT) } },
    { label: "Util.zpad_int small (floor: pack+pad)", n: 300000,
      run: -> { b = [SMALL_INT.to_s(16)].pack("H*"); "\x00" * (32 - b.bytesize) + b } },
    { label: "Util.zpad_int zero (current)", n: 300000,
      run: -> { Eth::Util.zpad_int(ZERO_INT) } },
    { label: "Util.zpad_int uint256 max (current)", n: 60000,
      run: -> { Eth::Util.zpad_int(MAX_UINT) } },
    { label: "Util.serialize_int_to_big_endian small", n: 100000,
      run: -> { Eth::Util.serialize_int_to_big_endian(SMALL_INT) } },
    { label: "Util.deserialize_big_endian_to_int 32B", n: 150000,
      run: -> { Eth::Util.deserialize_big_endian_to_int(BIN32) } },
    { label: "Util.big_endian_to_int 32B", n: 300000,
      run: -> { Eth::Util.big_endian_to_int(BIN32) } },
  ],
  "util.hex" => [
    # P1-2 (implemented): `hex?` used to allocate a MatchData after
    # `remove_hex_prefix` had already run `prefixed?`. It is now a single
    # `match?` with the optional prefix folded in, and `prefixed?` is
    # `start_with?`. Both are on the hot path of every codec entry point; the
    # floor cases are the bare regex / prefix test for comparison.
    { label: "Util.hex? binary 32B (current)", n: 200000,
      run: -> { Eth::Util.hex?(BIN32) } },
    { label: "Util.hex? binary 32B (floor: match?)", n: 500000,
      run: -> { BIN32.match?(/\A[0-9a-fA-F]*\z/) } },
    { label: "Util.hex? prefixed hex 32B (current)", n: 150000,
      run: -> { Eth::Util.hex?(HEX64_PREFIXED) } },
    { label: "Util.prefixed? (current)", n: 300000,
      run: -> { Eth::Util.prefixed?(HEX64_PREFIXED) } },
    { label: "Util.prefixed? (floor: start_with?)", n: 500000,
      run: -> { HEX64_PREFIXED.start_with?("0x", "0X") } },
    { label: "Util.remove_hex_prefix (current)", n: 200000,
      run: -> { Eth::Util.remove_hex_prefix(HEX64_PREFIXED) } },
    { label: "Util.hex_to_bin 32B", n: 80000,
      run: -> { Eth::Util.hex_to_bin(HEX64) } },
    { label: "Util.bin_to_hex 32B", n: 300000,
      run: -> { Eth::Util.bin_to_hex(BIN32) } },
    { label: "Util.prefix_hex", n: 300000,
      run: -> { Eth::Util.prefix_hex(HEX64) } },
  ],
  "util.keccak" => [
    # Counter-case: caching a Digest::Keccak instance looks like an obvious
    # win and is WRONG. In the `keccak` gem a Digest::Keccak instance is not
    # stateless: the first digest matches a fresh instance, every later
    # digest on the same instance differs, and `reset` does not restore
    # correctness (verified in benchmark/README.md). The reused-instance case
    # below therefore measures the cost of an optimisation that must not be
    # taken; it is kept so the number can be re-checked, not to be chased.
    { label: "Util.keccak256 64B (current)", n: 60000,
      run: -> { Eth::Util.keccak256(KECCAK_INPUT) } },
    { label: "Digest::Keccak.digest(input, 256) class method", n: 60000,
      run: -> { Digest::Keccak.digest(KECCAK_INPUT, 256) } },
    { label: "Digest::Keccak.new(256).digest", n: 60000,
      run: -> { Digest::Keccak.new(256).digest(KECCAK_INPUT) } },
    { label: "reused Digest::Keccak instance (UNSAFE, cost only)", n: 150000,
      run: -> { REUSED_KECCAK.digest(KECCAK_INPUT) } },
  ],
  "address" => [
    # P0-2 (implemented): `checksummed` used to rebuild
    # `unprefixed.chars.zip(checksum.chars)` and run a regex per character,
    # 40 times per address. It now compares bytes in one loop; the floor case
    # is the same algorithm written without the Address wrapper.
    { label: "Address#to_s (current)", n: 5000,
      run: -> { ADDR_OBJ.to_s } },
    { label: "Address#to_s (floor: getbyte loop)", n: 12000,
      run: -> { fast_checksummed(ADDR_HEX) } },
    { label: "Address#checksummed EIP-55 vector 0", n: 5000,
      run: -> { EIP55_OBJS[0].checksummed } },
    { label: "Address#checksummed EIP-55 vector 1", n: 5000,
      run: -> { EIP55_OBJS[1].checksummed } },
    { label: "Address#checksummed EIP-55 vector 2", n: 5000,
      run: -> { EIP55_OBJS[2].checksummed } },
    { label: "Address#checksummed EIP-55 vector 3", n: 5000,
      run: -> { EIP55_OBJS[3].checksummed } },
    { label: "Address#checksum (keccak only)", n: 40000,
      run: -> { ADDR_OBJ.send(:checksum) } },
    { label: "Address.new (full validation)", n: 40000,
      run: -> { Eth::Address.new(ADDR_HEX) } },
  ],
}

# Candidate replacement for `Address#checksummed`, kept here so the floor
# case measures a real implementation rather than a strawman. Verified
# byte-identical to the current implementation for the EIP-55 vectors and
# for the fixture address before it was used as a floor.
def fast_checksummed(addr)
  un = Eth::Util.remove_hex_prefix(addr)
  cs = Eth::Util.keccak256(un.downcase).unpack1("H*")
  out = +""
  i = 0
  while i < 40
    c = un[i]
    out << ((cs.getbyte(i) - 48) < 8 ? c.downcase : c.upcase)
    i += 1
  end
  "0x#{out}"
end

# Guard: if the candidate ever diverges from the current implementation the
# floor case is meaningless, so fail loudly instead of reporting a fake win.
mismatches = (EIP55 + [ADDR_HEX]).reject { |a| Eth::Address.new(a).to_s == fast_checksummed(a) }
raise "fast_checksummed diverges for #{mismatches.inspect}" unless mismatches.empty?

# Guard: the reused-instance counter-case must actually be unsafe, otherwise
# the "do not cache" conclusion in the docs is unfounded. `REUSED_KECCAK` has
# already been used by the fixture setup above, so it is past its first
# digest: comparing it against a fresh instance must now fail, and a third
# call must not equal a fourth (the instance does not converge either).
fresh = Digest::Keccak.new(256).digest(KECCAK_INPUT)
raise "reused keccak instance unexpectedly matched a fresh one" if REUSED_KECCAK.digest(KECCAK_INPUT) == fresh
raise "reused keccak instance unexpectedly stable" if REUSED_KECCAK.digest(KECCAK_INPUT) == REUSED_KECCAK.digest(KECCAK_INPUT)

EthBench.run("util", CASES)
