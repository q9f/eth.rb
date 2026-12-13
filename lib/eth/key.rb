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

require "json"
require "openssl"
require "rbsecp256k1"
require "scrypt"
require "securerandom"

# Provides the {Eth} module.
module Eth

  # The {Eth::Key} class to handle Secp256k1 private/public key-pairs.
  class Key

    # The number of secret-key operations (key pair creation, signing)
    # after which the shared libsecp256k1 context is replaced with a
    # freshly randomized one. libsecp256k1 recommends re-randomizing
    # "before every few computations involving secret keys" as a
    # defense-in-depth measure; renewal costs tens of microseconds per
    # context, which this interval amortizes to a fraction of a
    # microsecond per operation.
    CONTEXT_OPERATIONS_PER_RANDOMIZATION = 100

    # The shared randomized libsecp256k1 context used for key pair
    # creation, signing, and recovery, created on first use.
    #
    # Randomization is the side-channel hardening measure recommended by
    # libsecp256k1 for computations involving secret keys. Building a
    # randomized context costs tens of microseconds: it dominates
    # `Key.new`, while it is a small fraction of a single signing or
    # recovery operation, so one process-wide instance is created on
    # first use and shared.
    #
    # Renewal policy (stated, per the libsecp256k1 defense-in-depth
    # recommendation): the context object is replaced with a freshly
    # randomized one every {CONTEXT_OPERATIONS_PER_RANDOMIZATION}
    # secret-key operations, and whenever the process id changes, so a
    # `fork` child does not keep signing with the parent's blinding.
    # Replacing the object keeps the hot path lock-free; re-randomizing
    # in place would require a lock, and the replaced instance stays
    # valid until it is garbage-collected, so concurrent users of a
    # previously handed-out context are unaffected. The operation counter
    # is approximate under concurrent use.
    #
    # @return [Secp256k1::Context] a randomized context.
    # @api private
    def self.context
      if @context.nil? or @context_pid != Process.pid or @context_operations >= CONTEXT_OPERATIONS_PER_RANDOMIZATION
        @context = Secp256k1::Context.create
        @context_pid = Process.pid
        @context_operations = 0
      end
      @context
    end

    # Counts one secret-key operation (key pair creation or signing)
    # against the context renewal budget. Recovery does not consume the
    # budget, as it involves no secret key.
    #
    # @return [void]
    # @api private
    def self.track_secret_key_operation
      @context_operations += 1
    end

    # The {Eth::Key::Decrypter} class to handle PBKDF2-SHA-256 decryption.
    autoload :Decrypter, "eth/key/decrypter"

    # The {Eth::Key::Encrypter} class to handle PBKDF2-SHA-256 encryption.
    autoload :Encrypter, "eth/key/encrypter"

    # The `Secp256k1::PrivateKey` of the {Eth::Key} pair.
    attr_reader :private_key

    # The `Secp256k1::PublicKey` of the {Eth::Key} pair.
    attr_reader :public_key

    # Constructor of the {Eth::Key} class. Creates a new random key-pair
    # if no `priv` key is provided.
    #
    # @param priv [String] binary string of private key data.
    def initialize(priv: nil)

      # reuse the shared, randomized libsecp256k1 context
      ctx = Key.context

      # Creates a new random key pair (public, private) only when no private
      # key is supplied. Generating one unconditionally and discarding it was
      # pure waste: it costs a CSPRNG draw and a scalar multiplication that
      # the caller's `priv` immediately replaces.
      key = if priv.nil?
          ctx.generate_key_pair
        else

          # Converts hex private keys to binary strings.
          priv = Util.hex_to_bin priv if Util.hex? priv

          # Creates a keypair from existing private key data.
          ctx.key_pair_from_private_key priv
        end

      # Counts the key pair creation against the context renewal budget.
      Key.track_secret_key_operation

      # Sets the attributes.
      @private_key = key.private_key
      @public_key = key.public_key
    end

    # Signs arbitrary data without validation. Should not be used unless really
    # desired. See also: {Key.personal_sign}, {Key.sign_typed_data}, and
    # {Signature.recover}.
    #
    # @param blob [Object] that arbitrary data to be signed.
    # @param chain_id [Integer] the chain id the signature should be generated on.
    # @return [String] a hexa-decimal signature.
    def sign(blob, chain_id = nil)
      context = Key.context
      compact, recovery_id = context.sign_recoverable(@private_key, blob).compact

      # Counts the signing operation against the context renewal budget.
      Key.track_secret_key_operation

      signature = compact.bytes
      v = Chain.to_v recovery_id, chain_id
      leading_zero = true
      [v].pack("Q>").unpack("C*").each do |byte|
        leading_zero = false if byte > 0 and leading_zero
        signature.append byte unless leading_zero and byte === 0
      end
      Util.bin_to_hex signature.pack "c*"
    end

    # Prefixes a message with `\x19Ethereum Signed Message:` and signs
    # it in the common way used by many web3 wallets. Complies with
    # EIP-191 prefix `0x19` and version byte `0x45` (`E`). See also
    # {Signature.personal_recover}.
    # Ref: https://eips.ethereum.org/EIPS/eip-191
    #
    # @param message [String] the message string to be prefixed and signed.
    # @param chain_id [Integer] the chain id the signature should be generated on.
    # @return [String] an EIP-191 conform, hexa-decimal signature.
    def personal_sign(message, chain_id = nil)
      prefixed_message = Signature.prefix_message message
      hashed_message = Util.keccak256 prefixed_message
      sign hashed_message, chain_id
    end

    # Prefixes, hashes, and signes a typed data structure in the common
    # way used by many web3 wallets. Complies with EIP-191 prefix `0x19`
    # and EIP-712 version byte `0x01`. Supports `V3`, `V4`. See also
    # {Signature.recover_typed_data}.
    # Ref: https://eips.ethereum.org/EIPS/eip-712
    #
    # @param typed_data [Array] all the data in the typed data structure to be signed.
    # @param chain_id [Integer] the chain id the signature should be generated on.
    # @return [String] an EIP-712 conform, hexa-decimal signature.
    def sign_typed_data(typed_data, chain_id = nil)
      hash_to_sign = Eip712.hash typed_data
      sign hash_to_sign, chain_id
    end

    # Converts the private key data into a hexa-decimal string.
    #
    # @return [String] private key as hexa-decimal string.
    def private_hex
      Util.bin_to_hex @private_key.data
    end

    # Exports the private key bytes in a wrapper function to maintain
    # backward-compatibility with older versions of {Eth::Key}.
    #
    # @return [String] private key as packed byte-string.
    def private_bytes
      @private_key.data
    end

    # Converts the public key data into an uncompressed
    # hexa-decimal string.
    #
    # @return [String] public key as uncompressed hexa-decimal string.
    def public_hex
      Util.bin_to_hex @public_key.uncompressed
    end

    # Converts the public key data into an compressed
    # hexa-decimal string.
    #
    # @return [String] public key as compressed hexa-decimal string.
    def public_hex_compressed
      Util.bin_to_hex @public_key.compressed
    end

    # Exports the uncompressed public key bytes in a wrapper function to
    # maintain backward-compatibility with older versions of {Eth::Key}.
    #
    # @return [String] uncompressed public key as packed byte-string.
    def public_bytes
      @public_key.uncompressed
    end

    # Exports the compressed public key bytes.
    #
    # @return [String] compressed public key as packed byte-string.
    def public_bytes_compressed
      @public_key.compressed
    end

    # Exports the checksummed public address.
    #
    # @return [Eth::Address] compressed address as packed hex prefixed string.
    def address
      Util.public_key_to_address public_bytes
    end
  end
end
