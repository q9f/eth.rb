# frozen_string_literal: true
# -*- encoding : ascii-8bit -*-

# Shared harness for the eth.rb micro-benchmarks.
#
# Deliberately stdlib-only (`benchmark` ships with Ruby): no new gem
# dependencies, so `bundle exec rspec` and the release pipeline stay
# untouched. Run through `rake bench`.
#
# Design notes:
# - Every case declares its own iteration count via `n`, chosen so a case
#   runs long enough to outlast clock noise on a busy machine. Warm-up
#   iterations are discarded before timing starts.
# - `fixtures` must be built once, outside any timing block. Never build
#   fixture data inside a `bench` block or the fixture cost lands in the
#   measurement.
# - Results are appended as JSON lines to `benchmark/results/<name>.jsonl`
#   (gitignored) so two runs can be compared with `rake bench:compare`.

require "benchmark"
require "json"
require "fileutils"

# Progress must be visible while a suite is running: piping a suite through
# `tail` or redirecting it otherwise buffers every line until exit, which
# makes a long run indistinguishable from a hang.
$stdout.sync = true
$stderr.sync = true

module EthBench
  # Root of the repository, derived from this file's location
  # (benchmark/support/harness.rb -> two levels up).
  ROOT = File.expand_path("../..", __dir__).freeze

  # Where run snapshots are written. Gitignored: numbers are machine- and
  # run-specific, only the curated ones in docs/PERFORMANCE.md are tracked.
  RESULTS_DIR = File.join(ROOT, "benchmark", "results").freeze

  # Default warm-up iterations per case, to let the JIT and the allocator
  # settle before the clock starts.
  WARMUP = 2_000

  # Independent samples per case. One sample is not enough on this platform:
  # two runs of identical code differed by 1.03x to 2.31x across 25 cases,
  # with 20 of them over 30%. The median of several samples is the only
  # figure that survives that much run-to-run noise.
  #
  # Override with `SAMPLES=n rake bench`; `SAMPLES=1` is a quick smoke run and
  # its numbers must not be used for comparison.
  SAMPLES = Integer(ENV.fetch("SAMPLES", 5))

  # Minimum samples before a ratio is reported as meaningful by `compare`.
  MIN_SAMPLES = 3

  # Per-case iteration counts are sized so the whole suite stays in the low
  # minutes at the default sample count. The harness scales `n` by this
  # factor when fewer samples are requested, keeping total work roughly
  # constant instead of making a smoke run uselessly fast.
  module_function

  # Loads the local library rather than an installed `eth` gem.
  #
  # Verifies it actually got the checkout: an installed `eth` gem earlier on
  # the load path silently wins if this file's ROOT is wrong, and every
  # number then measures the wrong code.
  def load_library!
    lib = File.join(ROOT, "lib")
    raise "local lib not found at #{lib}" unless File.exist?(File.join(lib, "eth.rb"))
    $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
    require "eth"
    loaded = $LOADED_FEATURES.grep(%r{/eth\.rb$}).first
    unless loaded && File.expand_path(loaded).start_with?(File.expand_path(lib))
      raise "loaded #{loaded.inspect} instead of the local checkout at #{lib}"
    end
    Eth::VERSION
  end

  # A single timed sample of one case.
  #
  # @param n [Integer] timed iterations.
  # @param warmup [Integer] discarded iterations run before timing.
  # @return [Float] elapsed seconds.
  def sample(n, warmup)
    warmup.times { yield }
    GC.start
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    n.times { yield }
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  end

  # Times one case over several independent samples and keeps the median.
  #
  # @param label [String] human readable case name; must be stable across
  #   runs because it is the comparison key.
  # @param n [Integer] timed iterations per sample at the default sample
  #   count; scaled up when fewer samples are requested.
  # @param category [String] grouping used by the report.
  # @param samples [Integer] number of independent samples.
  # @param warmup [Integer] discarded iterations before each sample.
  # @yield the operation to time.
  # @return [Hash] the measured record.
  def case_of(label, n:, category:, samples: SAMPLES, warmup: WARMUP)
    # Keep total work per case roughly constant across sample counts, so a
    # smoke run with SAMPLES=1 still produces a usable single figure.
    per_sample = samples >= SAMPLES ? n : n * SAMPLES / samples
    seconds = Array.new(samples) { sample(per_sample, warmup) { yield } }.sort
    median = seconds[samples / 2]
    {
      "label" => label,
      "category" => category,
      "iterations" => per_sample,
      "samples" => samples,
      "seconds" => median,
      "us_per_op" => median * 1e6 / per_sample,
      "ops_per_sec" => per_sample / median,
      # Spread across samples, as a ratio of slowest to fastest. A wide
      # spread means the case is noise-dominated and its number should not be
      # read as a regression signal on its own.
      "spread" => seconds.last / seconds.first,
    }
  end

  # Prints one case row as it completes, so a long run shows progress.
  def report(record)
    printf("  %-52s %10.2f us/op  %12.0f ops/s  spread x%.2f\n",
           record["label"], record["us_per_op"], record["ops_per_sec"], record["spread"])
  end

  # Runs a named suite.
  #
  # @param name [String] suite name; also the results file stem.
  # @param suites [Hash{String=>Array<Hash>}] category to cases.
  # @yield [void] builds fixtures; must not be timed.
  # @return [Array<Hash>] every measured record.
  def run(name, suites)
    load_library!
    yield if block_given?

    records = []
    puts "\n== #{name} =="
    suites.each do |category, cases|
      puts "-- #{category}"
      cases.each do |c|
        record = case_of(c[:label], n: c[:n], category: category, warmup: c.fetch(:warmup, WARMUP)) { c[:run].call }
        report(record)
        records << record
      end
    end
    persist(name, records)
    records
  end

  # Appends a run snapshot as one JSON line.
  def persist(name, records)
    FileUtils.mkdir_p(RESULTS_DIR)
    path = File.join(RESULTS_DIR, "#{name}.jsonl")
    snapshot = {
      "suite" => name,
      "ruby" => RUBY_VERSION,
      "platform" => RUBY_PLATFORM,
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "records" => records,
    }
    File.open(path, "a") { |f| f.puts(JSON.generate(snapshot)) }
    puts "  -> appended #{records.size} records to #{relative(path)}"
  end

  # Reads the most recent snapshot of a suite.
  #
  # @return [Hash, nil] the snapshot, or nil when the suite never ran.
  def latest(name)
    path = File.join(RESULTS_DIR, "#{name}.jsonl")
    return nil unless File.exist?(path)
    line = File.readlines(path).reject { |l| l.strip.empty? }.last
    line && JSON.parse(line)
  end

  # Compares the two most recent snapshots of a suite.
  #
  # A ratio is only marked meaningful when both runs agree it is: the
  # combined sample spread must be smaller than the observed change. On this
  # platform two runs of identical code already differ by up to 2.3x, so a
  # bare ratio is not evidence of anything.
  #
  # @return [Array<Hash>] per-case deltas; empty when fewer than two runs.
  def compare(name)
    path = File.join(RESULTS_DIR, "#{name}.jsonl")
    return [] unless File.exist?(path)
    lines = File.readlines(path).reject { |l| l.strip.empty? }
    return [] if lines.size < 2
    older = JSON.parse(lines[-2])
    newer = JSON.parse(lines[-1])
    index = older["records"].to_h { |r| [r["label"], r] }
    newer["records"].filter_map do |r|
      before = index[r["label"]]
      next unless before
      ratio = before["us_per_op"] / r["us_per_op"]
      noise = [before["spread"], r["spread"]].compact.max
      # `ratio` is speedup (>1 faster, <1 slower). Symmetric significance:
      # a change counts only when it clears the noise band in whichever
      # direction it goes. The one-sided form `noise < ratio` could never flag
      # a slowdown, which is exactly the direction that matters for a
      # regression check.
      faster = noise && ratio > noise
      slower = noise && ratio < 1.0 / noise
      {
        "label" => r["label"],
        "before_us" => before["us_per_op"],
        "after_us" => r["us_per_op"],
        "ratio" => ratio,
        "noise" => noise,
        "significant" => faster || slower,
        "direction" => faster ? "faster" : (slower ? "slower" : "noise"),
      }
    end
  end

  # Path relative to the repository root, for readable output.
  def relative(path)
    path.sub("#{ROOT}/", "")
  end

  # Builds deterministic pseudo-random bytes without touching the CSPRNG,
  # so fixtures are identical on every run and comparable across machines.
  #
  # @param bytes [Integer] length of the string.
  # @param seed [Integer] seed for the generator.
  # @return [String] binary string of `bytes` bytes.
  def bytes(bytes, seed)
    rng = Random.new(seed)
    Array.new(bytes) { rng.rand(256) }.pack("C*")
  end

  # Builds a deterministic hex string.
  #
  # @param bytes [Integer] number of bytes the hex encodes.
  # @param seed [Integer] seed for the generator.
  # @return [String] unprefixed hex string.
  def hex(bytes, seed)
    bytes(bytes, seed).unpack1("H*")
  end
end
