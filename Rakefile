require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

task :default => :spec

# Micro-benchmarks. Not part of `default`: they are for local profiling and
# before/after comparison, and their numbers are machine-specific. Run with
# `rake bench`, compare the last two runs of a suite with `rake bench:compare`.
#
# Stdlib `benchmark` only, no extra gem dependency: the suites must keep
# running without touching Gemfile or the release pipeline.
namespace :bench do
  SUITES = %w[abi util rlp_key_tx].freeze

  desc "Run every benchmark suite"
  task :all do
    SUITES.each { |suite| ruby "benchmark/bench_#{suite}.rb" }
  end

  desc "Run one benchmark suite: rake bench:run[abi]"
  task :run, [:suite] do |_, args|
    suite = args[:suite] or raise ArgumentError, "usage: rake bench:run[abi|util|rlp_key_tx]"
    raise ArgumentError, "unknown suite #{suite}" unless SUITES.include?(suite)
    ruby "benchmark/bench_#{suite}.rb"
  end

  desc "Compare the last two runs of every suite"
  task :compare do
    $LOAD_PATH.unshift File.expand_path("benchmark/support", __dir__)
    require "harness"
    SUITES.each do |suite|
      rows = EthBench.compare(suite)
      if rows.empty?
        puts "#{suite}: need at least two runs to compare"
        next
      end
      puts "\n== #{suite} (previous -> latest) =="
      puts "   ratio > 1 faster, < 1 slower. 'noise' is the wider of the two"
      puts "   sample spreads; a change inside that band proves nothing."
      rows.each do |row|
        mark = { "faster" => "+ ", "slower" => "- ", "noise" => "~ " }[row["direction"]]
        printf("  %s%-50s %10.2f -> %10.2f us/op  x%.2f  noise x%.2f\n",
               mark, row["label"], row["before_us"], row["after_us"], row["ratio"], row["noise"] || 0)
      end
    end
  end
end

desc "Run every benchmark suite"
task :bench => "bench:all"
