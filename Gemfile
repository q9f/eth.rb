# frozen_string_literal: true

source "https://rubygems.org"

gem "bigdecimal", ENV.fetch("BIGDECIMAL_VERSION", "~> 4.0")
gem "openssl", ENV.fetch("OPENSSL_VERSION", "~> 4.0")

# Optional native RLP backend (eth-native, CRuby 4.0 only); enable with
# `bundle config set --local with native_rlp`. The default backend stays
# pure Ruby and eth-native is not added to the gemspec. Declared only on
# CRuby >= 4.0, so older CI legs never resolve it.
if RUBY_VERSION.to_f >= 4.0
  group :native_rlp do
    gem "eth-native", "~> 0.1"
  end
end

group :test, :development do
  gem "bundler", ">= 2.4"
  gem "pry", "~> 0.15"
  gem "rake", "~> 13.2"
  gem "rdoc", "~> 6.13"
  gem "rspec", "~> 3.13"
  gem "rufo", "~> 0.18"
  gem "simplecov", "~> 0.22"
  gem "simplecov-cobertura", "~> 3.0"
  gem "yard", "~> 0.9"
end

gemspec
