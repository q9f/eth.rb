# frozen_string_literal: true
# coding: utf-8

lib = File.expand_path("lib", __dir__).freeze
$LOAD_PATH.unshift lib unless $LOAD_PATH.include? lib

require "eth/version"

Gem::Specification.new do |spec|
  spec.name = "eth"
  spec.version = Eth::VERSION
  spec.authors = ["Steve Ellis", "Afri Schoedon"]
  spec.email = ["email@steveell.is", "ruby@q9f.cc"]

  spec.summary = %q{Ruby Ethereum library.}
  spec.description = %q{Library to handle Ethereum accounts, messages, and transactions.}
  spec.homepage = "https://github.com/q9f/eth.rb"
  spec.license = "Apache-2.0"

  spec.metadata = {
    "bug_tracker_uri" => "https://github.com/q9f/eth.rb/issues",
    "changelog_uri" => "https://github.com/q9f/eth.rb/blob/main/CHANGELOG.md",
    "documentation_uri" => "https://q9f.github.io/eth.rb/",
    "github_repo" => "https://github.com/q9f/eth.rb",
    "rubygems_mfa_required" => "true",
    "source_code_uri" => "https://github.com/q9f/eth.rb",
  }.freeze

  # Benchmarks and design docs are development-only: they must not ship in
  # the gem, otherwise `require "eth"` in a consumer can pick up
  # benchmark/support/harness.rb and the results snapshots.
  spec.files = `git ls-files -z`.split("\x0").reject { |f| f.match(%r{^(test|spec|features|benchmark|docs)/}) }
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{^exe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib", "abis"]
  spec.test_files = spec.files.grep %r{^(test|spec|features)/}

  spec.platform = Gem::Platform::RUBY
  spec.required_ruby_version = ">= 3.0", "< 5.0"

  # bigdecimal for big decimals ;)
  spec.add_dependency "bigdecimal", ">= 3.1", "< 5.0"

  # forwardable for contracts meta programming
  spec.add_dependency "forwardable", "~> 1.3"

  # keccak for hashing everything in ethereum
  spec.add_dependency "keccak", "~> 1.3"

  # konstructor gem for overloading constructors
  spec.add_dependency "konstructor", "~> 1.0"

  # rbsecp256k1 for key-pairs and signatures
  spec.add_dependency "rbsecp256k1", "~> 6.0"

  # openssl for encrypted key derivation
  spec.add_dependency "openssl", ">= 3.3", "< 5.0"

  # base64 is required explicitly in Ruby >= 3.4
  spec.add_dependency "base64", "~> 0.1"

  # scrypt for encrypted key derivation
  spec.add_dependency "scrypt", "~> 3.0"

  # bls12-381 for BLS signatures and pairings
  spec.add_dependency "bls12-381", "~> 0.3"

  # httpx for HTTP/2 and persistent connections
  spec.add_dependency "httpx", "~> 1.6"
end
