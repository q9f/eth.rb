# -*- encoding : ascii-8bit -*-

require "spec_helper"

describe Rlp do
  describe ".encode .decode" do

    # load official ethereum/tests fixtures for RLPs
    let(:rlp_tests_file) { File.read "spec/fixtures/ethereum/tests/RLPTests/rlptest.json", :encoding => "ascii-8bit" }
    subject(:rlp_tests) { JSON.parse rlp_tests_file }

    it "can encode rlp" do
      rlp_tests.each do |test|
        object = test.last["in"]

        # big integers defined as '#' will be treated as numbers
        object = object.delete("#").to_i if object.is_a? String and object.include? "#"

        # we compare the hex output without prefix in down case
        expected_rlp = Util.remove_hex_prefix test.last["out"].downcase
        encoded = Rlp.encode object
        expect(Util.bin_to_hex encoded).to eq expected_rlp
        expect(encoded).to eq Util.hex_to_bin expected_rlp
      end
    end

    it "can decode rlp" do
      rlp_tests.each do |test|
        expected = test.last["in"]

        # big integers defined as '#' will be treated as numbers
        expected = expected.delete("#").to_i if expected.is_a? String and expected.include? "#"

        # we compare the hex output without prefix in down case
        rlp = Util.remove_hex_prefix test.last["out"].downcase
        decoded = Rlp.decode rlp

        # we have to work with assumptions here, if the input is to be expected
        # a numeric, we also deserialize it for test-convenience
        decoded = Util.deserialize_big_endian_to_int decoded if expected.is_a? Numeric

        # another very specific assumption: for the multilist test case,
        # we need to specifically deserialize the entire list first
        multilist = Rlp::Sedes::List.new elements: [Rlp::Sedes.binary, [Rlp::Sedes.big_endian_int], Rlp::Sedes.big_endian_int]
        decoded = multilist.deserialize decoded if test.first == "multilist"

        expect(decoded).to eq expected
      end
    end

    it "can do both ways, back and forth" do
      rlp_tests.each do |test|
        object = test.last["in"]

        # big integers defined as '#' will be treated as numbers
        object = object.delete("#").to_i if object.is_a? String and object.include? "#"

        # we compare the hex output without prefix in down case
        rlp = Util.remove_hex_prefix test.last["out"].downcase
        encoded = Rlp.encode object
        expect(Util.bin_to_hex encoded).to eq rlp
        expect(encoded).to eq Util.hex_to_bin rlp
        decoded = Rlp.decode encoded

        # we have to work with assumptions here, if the input is to be expected
        # a numeric, we also deserialize it for test-convenience
        decoded = Util.deserialize_big_endian_to_int decoded if object.is_a? Numeric

        # another very specific assumption: for the multilist test case,
        # we need to specifically deserialize the entire list first
        multilist = Rlp::Sedes::List.new elements: [Rlp::Sedes.binary, [Rlp::Sedes.big_endian_int], Rlp::Sedes.big_endian_int]
        decoded = multilist.deserialize decoded if test.first == "multilist"

        expect(decoded).to eq object
        encoded_again = Rlp.encode decoded
        expect(Util.bin_to_hex encoded_again).to eq rlp
        expect(encoded_again).to eq Util.hex_to_bin rlp
      end
    end

    it "encodes custom sedes classes and objects of unknown type" do
      custom = Class.new do
        def self.serialize(obj)
          Util.int_to_big_endian obj.value
        end

        def self.deserialize(_serial)
          nil
        end

        attr_reader :value

        def initialize(value)
          @value = value
        end
      end
      object = custom.new(1)
      expect(Rlp.encode object).to eq "\x01"
      expect(Rlp.encode [object]).to eq "\xc1\x01"
    end

    it "raises the same errors as the sedes pipeline for unsupported shapes" do
      expect { Rlp.encode(nil) }.to raise_error TypeError, /Did not find sedes/
      expect { Rlp.encode([nil]) }.to raise_error TypeError, /Did not find sedes/
      expect { Rlp.encode([:a]) }.to raise_error TypeError, /Did not find sedes/
      expect { Rlp.encode([Rlp::Data.new("ab")]) }.to raise_error TypeError, /Did not find sedes/
      expect { Rlp.encode(-1) }.to raise_error TypeError, /Did not find sedes/
      expect { Rlp.encode([-1]) }.to raise_error TypeError, /Did not find sedes/
    end
  end
end
