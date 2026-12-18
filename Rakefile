require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

# Runs the full spec suite with eth-native loaded after eth.rb (require
# "eth", then require "eth/native"), asserting that the optional native
# gem does not alter any core behaviour when both are present.
desc "Run the spec suite with eth.rb loaded first and eth-native loaded second"
task :"spec:with_native" do
  # RUBYOPT consumes the character right after each -r, so "-reth/native"
  # loads eth first and eth/native second (bundle exec puts both gems on
  # the load path).
  ENV["RUBYOPT"] = "-reth -reth/native"
  sh 'ruby -reth -reth/native -e \'abort "eth-native failed to load" unless defined?(Eth::Native::Abi) && Eth::Native.available? && Eth::Native::Rlp.respond_to?(:encode)\''
  Rake::Task["spec"].invoke
end

task :default => :spec
