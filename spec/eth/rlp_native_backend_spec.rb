# Copyright (c) 2016-2025 The Ruby-Eth Contributors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

require "spec_helper"

# Only effective when the optional eth-native gem is installed (e.g. via
# `bundle config set --local with native_rlp` on this working branch);
# otherwise the examples skip and the default backend stays pure Ruby.
native_available = begin
    require "eth/native"
    defined?(Eth::Native::Rlp) ? true : false
  rescue LoadError
    false
  end

RSpec.describe "Rlp native backend" do
  let(:rlp_tests) do
    JSON.parse File.read("spec/fixtures/ethereum/tests/RLPTests/rlptest.json", encoding: "ascii-8bit")
  end

  def outcome
    yield
  rescue StandardError => e
    e
  end

  around do |example|
    if native_available
      Rlp.disable_native_backend!
      example.run
      Rlp.disable_native_backend!
    else
      skip "eth-native is not installed"
    end
  end

  it "defaults to the pure-Ruby backend" do
    expect(Rlp.native_backend?).to be false
  end

  it "activates the native backend when enabled and self-checked" do
    expect(Rlp.enable_native_backend!).to be true
    expect(Rlp.native_backend?).to be true
  end

  it "encodes official vectors identically with the native backend" do
    Rlp.enable_native_backend!
    rlp_tests.each do |name, test|
      object = test["in"]
      object = object.delete("#").to_i if object.is_a?(String) && object.include?("#")
      expected_rlp = Util.remove_hex_prefix test["out"].downcase
      expect(Util.bin_to_hex(Rlp.encode(object))).to eq(expected_rlp), "fixture #{name}"
    end
  end

  it "decodes official vectors identically with the native backend" do
    Rlp.enable_native_backend!
    rlp_tests.each do |name, test|
      rlp = Util.remove_hex_prefix test["out"].downcase
      binary = Util.hex_to_bin rlp
      expect(Rlp.decode(rlp)).to eq(Rlp::Decoder.perform(binary)), "fixture #{name}"
    end
  end

  it "preserves error categories and messages with the native backend" do
    Rlp.enable_native_backend!
    decode_errors = ["\x81\x00".b, "\xb8\x00a".b, "\xc0\x01".b, "", nil, 1, :sym]
    decode_errors.each do |input|
      routed = outcome { Rlp.decode(input) }
      reference = outcome { Rlp::Decoder.perform(input) }
      expect(routed.class).to eq(reference.class), input.inspect
      expect(routed.message).to eq(reference.message), input.inspect
    end

    fallback_inputs = [{ "hash" => 1 }, -1, Eth::Rlp::Data.new("raw"), 1.5]
    fallback_inputs.each do |input|
      routed = outcome { Rlp.encode(input) }
      reference = outcome { Rlp::Encoder.perform(input) }
      expect(routed.class).to eq(reference.class), input.inspect
      if routed.is_a?(Exception)
        expect(routed.message).to eq(reference.message), input.inspect
      else
        expect(routed).to eq(reference), input.inspect
      end
    end
  end

  it "keeps the pure-Ruby backend when ETH_NATIVE=0" do
    original = ENV["ETH_NATIVE"]
    ENV["ETH_NATIVE"] = "0"
    begin
      expect(Rlp.enable_native_backend!).to be false
      expect(Rlp.native_backend?).to be false
      expect(Rlp.encode([1, "x"])).to eq(Rlp::Encoder.perform([1, "x"]))
    ensure
      ENV["ETH_NATIVE"] = original
    end
  end

  it "returns to the pure-Ruby backend when disabled" do
    Rlp.enable_native_backend!
    expect(Rlp.native_backend?).to be true
    Rlp.disable_native_backend!
    expect(Rlp.native_backend?).to be false
    expect(Rlp.encode([1, "x"])).to eq(Rlp::Encoder.perform([1, "x"]))
  end
end
