# -*- encoding : ascii-8bit -*-

require "spec_helper"

describe Abi::Decoder do
  subject(:t_bool) { Abi::Type.parse "bool" }
  subject(:t_uint_8) { Abi::Type.parse "uint8" }
  subject(:t_int_8) { Abi::Type.parse "int8" }
  subject(:t_ureal_128_128) { Abi::Type.parse "ureal128x128" }
  subject(:t_real_128_128) { Abi::Type.parse "real128x128" }
  subject(:t_bytes) { Abi::Type.parse "bytes" }
  subject(:t_bytes_8) { Abi::Type.parse "bytes8" }
  subject(:t_hash_20) { Abi::Type.parse "hash20" }
  subject(:t_hash_32) { Abi::Type.parse "hash32" }
  subject(:t_address) { Abi::Type.parse "address" }

  it "can decode types" do

    # https://github.com/cryptape/ruby-ethereum-abi/blob/90d4fa3fc6b568581165eaacdc506b9b9b49e520/test/abi_test.rb#L105
    expect(Abi::Decoder.type(t_address, Abi::Encoder.type(t_address, "0x" + "ff" * 20))).to eq "0x" + "ff" * 20

    expect(Abi::Decoder.type(t_bytes, Abi::Encoder.type(t_bytes, "\x01\x02\x03"))).to eq "\x01\x02\x03"

    expect(Abi::Decoder.type(t_bytes_8, Abi::Encoder.type(t_bytes_8, "\x01\x02\x03"))).to eq ("\x01\x02\x03" + "\x00" * 5)

    expect(Abi::Decoder.type(t_hash_20, Abi::Encoder.type(t_hash_20, "ff" * 20))).to eq ("\xff" * 20)

    expect(Abi::Decoder.type(t_uint_8, Abi::Encoder.type(t_uint_8, 0))).to eq 0
    expect(Abi::Decoder.type(t_uint_8, Abi::Encoder.type(t_uint_8, 255))).to eq 255

    expect(Abi::Decoder.type(t_int_8, Abi::Encoder.type(t_int_8, -128))).to eq -128
    expect(Abi::Decoder.type(t_int_8, Abi::Encoder.type(t_int_8, 127))).to eq 127

    expect(Abi::Decoder.type(t_ureal_128_128, Abi::Encoder.type(t_ureal_128_128, 0))).to eq 0
    expect(Abi::Decoder.type(t_ureal_128_128, Abi::Encoder.type(t_ureal_128_128, 125.125))).to eq 125.125
    expect(Abi::Decoder.type(t_ureal_128_128, Abi::Encoder.type(t_ureal_128_128, 2 ** 128 - 1))).to eq (2 ** 128 - 1).to_f

    expect(Abi::Decoder.type(t_real_128_128, Abi::Encoder.type(t_real_128_128, 1))).to eq 1
    expect(Abi::Decoder.type(t_real_128_128, Abi::Encoder.type(t_real_128_128, -1))).to eq -1
    expect(Abi::Decoder.type(t_real_128_128, Abi::Encoder.type(t_real_128_128, 125.125))).to eq 125.125
    expect(Abi::Decoder.type(t_real_128_128, Abi::Encoder.type(t_real_128_128, -125.125))).to eq -125.125
    expect(Abi::Decoder.type(t_real_128_128, Abi::Encoder.type(t_real_128_128, 2 ** 127 - 1))).to eq (2 ** 127 - 1).to_f
    expect(Abi::Decoder.type(t_real_128_128, Abi::Encoder.type(t_real_128_128, -2 ** 127))).to eq -2 ** 127

    expect(Abi::Decoder.type(t_bool, Abi::Encoder.type(t_bool, true))).to eq true
    expect(Abi::Decoder.type(t_bool, Abi::Encoder.type(t_bool, false))).to eq false

    # uncovered edge case
    expect(Abi::Decoder.type(Abi::Type.new("hash", 32, [1]), "8cb9d52661513ac5490483c79ac715f5")).to eq ["8cb9d52661513ac5490483c79ac715f5"]

    # an address word that is not 32 bytes keeps the original validation path
    short_word = ("\x00" * 11) + ("\xcd" * 20)
    expect { Abi::Decoder.type(t_address, short_word) }.to raise_error Address::CheckSumError

    # a word longer than 32 bytes keeps the validation path as well
    long_word = ("\x00" * 12) + ("\xcd" * 20) + "\x01"
    expect { Abi::Decoder.type(t_address, long_word) }.to raise_error Address::CheckSumError

    # the guard is by bytesize: a multibyte word of 32 characters is not 32 bytes
    multibyte_word = "é" * 32
    expect { Abi::Decoder.type(t_address, multibyte_word) }.to raise_error Address::CheckSumError
  end

  it "can decode primitive types" do

    # https://github.com/cryptape/ruby-ethereum-abi/blob/90d4fa3fc6b568581165eaacdc506b9b9b49e520/test/abi_test.rb#L105
    expect(Abi::Decoder.primitive_type(t_address, Abi::Encoder.primitive_type(t_address, "0x" + "ff" * 20))).to eq "0x" + "ff" * 20

    expect(Abi::Decoder.primitive_type(t_bytes, Abi::Encoder.primitive_type(t_bytes, "\x01\x02\x03"))).to eq "\x01\x02\x03"

    expect(Abi::Decoder.primitive_type(t_bytes_8, Abi::Encoder.primitive_type(t_bytes_8, "\x01\x02\x03"))).to eq ("\x01\x02\x03" + "\x00" * 5)

    expect(Abi::Decoder.primitive_type(t_hash_20, Abi::Encoder.primitive_type(t_hash_20, "ff" * 20))).to eq ("\xff" * 20)

    expect(Abi::Decoder.primitive_type(t_uint_8, Abi::Encoder.primitive_type(t_uint_8, 0))).to eq 0
    expect(Abi::Decoder.primitive_type(t_uint_8, Abi::Encoder.primitive_type(t_uint_8, 255))).to eq 255

    expect(Abi::Decoder.primitive_type(t_int_8, Abi::Encoder.primitive_type(t_int_8, -128))).to eq -128
    expect(Abi::Decoder.primitive_type(t_int_8, Abi::Encoder.primitive_type(t_int_8, 127))).to eq 127

    expect(Abi::Decoder.primitive_type(t_ureal_128_128, Abi::Encoder.primitive_type(t_ureal_128_128, 0))).to eq 0
    expect(Abi::Decoder.primitive_type(t_ureal_128_128, Abi::Encoder.primitive_type(t_ureal_128_128, 125.125))).to eq 125.125
    expect(Abi::Decoder.primitive_type(t_ureal_128_128, Abi::Encoder.primitive_type(t_ureal_128_128, 2 ** 128 - 1))).to eq (2 ** 128 - 1).to_f

    expect(Abi::Decoder.primitive_type(t_real_128_128, Abi::Encoder.primitive_type(t_real_128_128, 1))).to eq 1
    expect(Abi::Decoder.primitive_type(t_real_128_128, Abi::Encoder.primitive_type(t_real_128_128, -1))).to eq -1
    expect(Abi::Decoder.primitive_type(t_real_128_128, Abi::Encoder.primitive_type(t_real_128_128, 125.125))).to eq 125.125
    expect(Abi::Decoder.primitive_type(t_real_128_128, Abi::Encoder.primitive_type(t_real_128_128, -125.125))).to eq -125.125
    expect(Abi::Decoder.primitive_type(t_real_128_128, Abi::Encoder.primitive_type(t_real_128_128, 2 ** 127 - 1))).to eq (2 ** 127 - 1).to_f
    expect(Abi::Decoder.primitive_type(t_real_128_128, Abi::Encoder.primitive_type(t_real_128_128, -2 ** 127))).to eq -2 ** 127

    expect(Abi::Decoder.primitive_type(t_bool, Abi::Encoder.primitive_type(t_bool, true))).to eq true
    expect(Abi::Decoder.primitive_type(t_bool, Abi::Encoder.primitive_type(t_bool, false))).to eq false

    # uncovered edge-cases
    expect { Abi::Decoder.primitive_type(Abi::Type.new("foo", 32, []), "bar") }.to raise_error Abi::DecodingError
  end

  it "rejects malformed boolean words" do

    # The ABI encodes a bool as a uint8 restricted to 0 or 1, left-padded to
    # 32 bytes, so every byte ahead of the last must be zero and the last must
    # be either 0 or 1. See the Solidity ABI spec and go-ethereum's readBool
    # (errBadBool).
    valid_true = Abi::Encoder.type(t_bool, true)
    valid_false = Abi::Encoder.type(t_bool, false)
    expect(Abi::Decoder.type(t_bool, valid_true)).to eq true
    expect(Abi::Decoder.type(t_bool, valid_false)).to eq false

    # a last byte other than 0 or 1 must be rejected, not silently read as false
    word_two = Util.zpad_int 2
    expect { Abi::Decoder.type(t_bool, word_two) }.to raise_error Abi::DecodingError
    expect { Abi::Decoder.primitive_type(t_bool, word_two) }.to raise_error Abi::DecodingError

    # non-zero high bytes must be rejected, not silently read as true
    dirty_true = Util.zpad_int((1 << 16) | 1)
    expect { Abi::Decoder.type(t_bool, dirty_true) }.to raise_error Abi::DecodingError
    expect { Abi::Decoder.primitive_type(t_bool, dirty_true) }.to raise_error Abi::DecodingError

    # the full head/tail decoder rejects it too
    expect { Abi.decode(["bool"], word_two) }.to raise_error Abi::DecodingError
  end

  describe "static arrays with dynamic elements" do
    let(:tuple_type) { Abi::Type.parse("(string)", [{ "type" => "string" }]) }
    let(:array_type) do
      t = Abi::Type.parse("(string)[2]", [{ "type" => "string" }])
      t.instance_variable_set(:@size, 64)
      t
    end
    let(:enc0) { Abi::Encoder.type(tuple_type, ["foo"]) }
    let(:enc1) { Abi::Encoder.type(tuple_type, ["bar"]) }

    it "decodes static arrays" do
      off0 = Abi::Encoder.type(Abi::Type.size_type, 64)
      off1 = Abi::Encoder.type(Abi::Type.size_type, 64 + enc0.size)
      arg = off0 + off1 + enc0 + enc1
      expect(Abi::Decoder.type(array_type, arg)).to eq [["foo"], ["bar"]]
    end

    it "raises on insufficient data" do
      short_arg = Abi::Encoder.type(Abi::Type.size_type, 0)
      expect { Abi::Decoder.type(array_type, short_arg) }.to raise_error Abi::DecodingError, /Wrong data size/
    end

    it "raises on out of bounds offset" do
      off0 = Abi::Encoder.type(Abi::Type.size_type, 0)
      off1 = Abi::Encoder.type(Abi::Type.size_type, 64 + enc0.size)
      arg = off0 + off1 + enc0 + enc1
      expect { Abi::Decoder.type(array_type, arg) }.to raise_error Abi::DecodingError, /Offset out of bounds/
    end
  end

  describe "tuple arrays" do
    let(:dynamic_components) do
      [
        { "name" => "count", "type" => "uint256" },
        { "name" => "label", "type" => "string" },
      ]
    end
    let(:static_components) do
      [
        { "name" => "count", "type" => "uint256" },
        { "name" => "flag", "type" => "uint8" },
      ]
    end

    let(:dynamic_array_type) { Abi::Type.parse("(uint256,string)[]", dynamic_components) }
    let(:static_array_type) { Abi::Type.parse("(uint256,string)[2]", dynamic_components) }
    let(:static_tuple_array_type) { Abi::Type.parse("(uint256,uint8)[2]", static_components) }

    it "decodes dynamic arrays of tuples" do
      values = [[8, "hotel"], [9, "india"]]
      encoded = Abi::Encoder.type(dynamic_array_type, values)
      expect(Abi::Decoder.type(dynamic_array_type, encoded)).to eq values
    end

    it "decodes static arrays of tuples with dynamic members" do
      values = [[10, "juliet"], [11, "kilo"]]
      encoded = Abi::Encoder.type(static_array_type, values)
      expect(Abi::Decoder.type(static_array_type, encoded)).to eq values
    end

    it "decodes static arrays of tuples with static members" do
      values = [[12, 1], [13, 0]]
      encoded = Abi::Encoder.type(static_tuple_array_type, values)
      expect(Abi::Decoder.type(static_tuple_array_type, encoded)).to eq values
    end

    it "decodes nested arrays of tuples" do
      nested_type = Abi::Type.parse("(uint256,string)[][2]", dynamic_components)
      values = [
        [[14, "lima"]],
        [[15, "mike"], [16, "november"]],
      ]
      encoded = Abi::Encoder.type(nested_type, values)
      expect(Abi::Decoder.type(nested_type, encoded)).to eq values
    end
  end

  describe "ZST robustness" do
    it "rejects self-referential dynamic array offsets" do
      payload = "0000000000000000000000000000000000000000000000000000000000000020" \
                "0000000000000000000000000000000000000000000000000000000000000002" \
                "0000000000000000000000000000000000000000000000000000000000000020" \
                "0000000000000000000000000000000000000000000000000000000000000020"
      data = Util.hex_to_bin(payload)
      expect { Abi.decode(["uint256[][]"], data) }.to raise_error Abi::DecodingError
    end
  end
end
