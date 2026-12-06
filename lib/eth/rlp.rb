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

# -*- encoding : ascii-8bit -*-

require "eth/rlp/decoder"
require "eth/rlp/encoder"
require "eth/rlp/sedes"
require "eth/util"

# Provides the {Eth} module.
module Eth

  # Provides an recursive-length prefix (RLP) encoder and decoder.
  module Rlp
    extend self

    # The Rlp module exposes a variety of exceptions grouped as {RlpException}.
    class RlpException < StandardError; end

    # An error-type to point out RLP-encoding errors.
    class EncodingError < RlpException; end

    # An error-type to point out RLP-decoding errors.
    class DecodingError < RlpException; end

    # An error-type to point out RLP-type serialization errors.
    class SerializationError < RlpException; end

    # An error-type to point out RLP-type serialization errors.
    class DeserializationError < RlpException; end

    # A wrapper to represent already RLP-encoded data.
    class Data < String; end

    # Whether the optional eth-native backend was explicitly enabled.
    # The default backend is always the pure-Ruby implementation; eth.rb
    # does not depend on eth-native and never switches automatically.
    @native_backend = false

    # Performes an {Eth::Rlp::Encoder} on any ruby object.
    #
    # Routes to the enabled eth-native backend, whose results are
    # differential-tested against this implementation, or falls back to the
    # pure-Ruby {Eth::Rlp::Encoder}.
    #
    # @param obj [Object] any ruby object.
    # @return [String] a packed, RLP-encoded item.
    def encode(obj)
      return Eth::Native::Rlp.encode(obj) if native_backend?
      Rlp::Encoder.perform obj
    end

    # Performes an {Eth::Rlp::Decoder} on any RLP-encoded item.
    #
    # Routes to the enabled eth-native backend, whose results are
    # differential-tested against this implementation, or falls back to the
    # pure-Ruby {Eth::Rlp::Decoder}.
    #
    # @param rlp [String] a packed, RLP-encoded item.
    # @return [Object] a decoded ruby object.
    def decode(rlp)
      return Eth::Native::Rlp.decode(rlp) if native_backend?
      Rlp::Decoder.perform rlp
    end

    # Opts in to the eth-native acceleration for {encode} and {decode}.
    #
    # Requires the `eth-native` gem (CRuby 4.0 only). Loading and self-check
    # failures surface here as `Eth::Native::LoadError`. `ETH_NATIVE=0`
    # keeps the backend inactive even after enabling.
    #
    # @return [Boolean] true when the backend became active.
    # @raise [LoadError] if eth-native is not installed or fails self-check.
    def enable_native_backend!
      unless defined? Eth::Native
        begin
          require "eth/native"
        rescue LoadError
          raise LoadError, "the native RLP backend requires the eth-native gem"
        end
      end
      @native_backend = true
      native_backend?
    end

    # Returns to the pure-Ruby implementation.
    #
    # @return [Boolean] false.
    def disable_native_backend!
      @native_backend = false
    end

    # Reports whether {encode}/{decode} currently route through the
    # eth-native extension: explicitly enabled, loaded, self-checked, and
    # not disabled via ETH_NATIVE=0.
    #
    # @return [Boolean] true when calls are routed to the native backend.
    def native_backend?
      @native_backend && defined?(Eth::Native::Rlp) && Eth::Native.available? && !Eth::Native.disabled?
    end
  end
end
