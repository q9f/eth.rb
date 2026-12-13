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

# Provides the {Eth} module.
module Eth

  # Provides an recursive-length prefix (RLP) encoder and decoder.
  module Rlp

    # Provides an RLP-encoder.
    module Encoder
      extend self

      # Encodes a Ruby object in RLP format.
      #
      # Integers, strings, and arrays — the shapes every transaction and
      # payload in this library is made of — are encoded in one pass. The
      # generic path through {Sedes.infer} builds a `List` sedes for every
      # nesting level and serializes each element again, which is pure
      # overhead for those shapes. Anything else (custom sedes, list-like
      # objects) still goes through `Sedes.infer`, so behavior is unchanged.
      #
      # @param obj [Object] a Ruby object.
      # @return [String] the RLP encoded item.
      # @raise [Eth::Rlp::EncodingError] in the rather unlikely case that the item
      #     is too big to encode (will not happen).
      # @raise [Eth::Rlp::SerializationError] if the serialization fails.
      def perform(obj)

        # custom sedes types decide their own serialization
        return encode_generic(obj) if Sedes.sedes? obj.class

        if obj.instance_of? Integer
          raise TypeError, "Did not find sedes handling type #{obj.class.name}" if obj < 0
          encode_primitive obj.zero? ? Constant::BYTE_EMPTY : Util.int_to_big_endian(obj)
        elsif obj.instance_of? String
          encode_primitive obj
        elsif obj.instance_of? Array
          encode_list obj
        else
          encode_generic obj
        end
      end

      private

      # Encodes an object through the sedes pipeline.
      def encode_generic(obj)
        encode_raw Sedes.infer(obj).serialize(obj)
      end

      # Encodes the raw item.
      def encode_raw(item)
        return item if item.instance_of? Rlp::Data
        return encode_primitive item if Util.primitive? item
        return encode_list item if Util.list? item
        raise EncodingError "Cannot encode object of type #{item.class.name}"
      end

      # Encodes a single primitive.
      def encode_primitive(item)
        return Util.str_to_bytes item if item.size == 1 && item.ord < Constant::PRIMITIVE_PREFIX_OFFSET
        payload = Util.str_to_bytes item
        prefix = length_prefix payload.size, Constant::PRIMITIVE_PREFIX_OFFSET
        "#{prefix}#{payload}"
      end

      # Encodes a single list. Each element is an Integer, a String, or a
      # nested Array; anything else is serialized through its sedes, exactly
      # as `Sedes.infer` would have done for it.
      def encode_list(list)
        payload = String.new(encoding: Encoding::BINARY)
        i = 0
        while i < list.size
          item = list[i]
          payload << if item.instance_of? Integer
            raise TypeError, "Did not find sedes handling type #{item.class.name}" if item < 0
            encode_primitive item.zero? ? Constant::BYTE_EMPTY : Util.int_to_big_endian(item)
          elsif item.instance_of? String
            encode_primitive item
          elsif item.instance_of? Array
            encode_list item
          else
            encode_generic item
          end
          i += 1
        end
        prefix = length_prefix payload.size, Constant::LIST_PREFIX_OFFSET
        "#{prefix}#{payload}"
      end

      # Determines a length prefix.
      def length_prefix(length, offset)
        if length < Constant::SHORT_LENGTH_LIMIT
          (offset + length).chr
        elsif length < Constant::LONG_LENGTH_LIMIT
          length_string = Util.int_to_big_endian length
          length_len = (offset + Constant::SHORT_LENGTH_LIMIT - 1 + length_string.size).chr
          "#{length_len}#{length_string}"
        else
          raise EncodingError, "Length greater than 256**8: #{length}"
        end
      end
    end
  end
end
