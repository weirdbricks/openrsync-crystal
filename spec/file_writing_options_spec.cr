require "./spec_helper"

# The switches that decide how a received file is written and how much this side
# will allocate for a length a peer named: `--fsync`, `--preallocate`,
# `--open-noatime` and `--max-alloc`. The size grammar and its refusals are the
# core's own, so a value means the same thing on both ends of a transfer.
class FileWritingOptionsTest < Minitest::Test
  def test_a_flagless_line_writes_plainly
    options = Command.parse(%w[src/ dest]).options

    refute options.fsync
    refute options.preallocate
    refute options.open_noatime
    assert_equal Core::Session::DEFAULT_MAX_ALLOC, options.max_alloc
    assert_nil options.max_alloc_arg
  end

  def test_the_file_writing_switches_are_flags
    options = Command.parse(
      %w[--fsync --preallocate --open-noatime src/ dest]).options

    assert options.fsync
    assert options.preallocate
    assert options.open_noatime
  end

  # `--no-open-noatime` is one of the negations rsync 3.5.0 itself accepts
  # (measured); the other two have none, and this port follows that split.
  def test_only_the_negation_rsync_knows_is_accepted
    refute Command.parse(%w[--open-noatime --no-open-noatime src/ dest])
      .options.open_noatime

    %w[--no-fsync --no-preallocate].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }

      assert_includes error.message.to_s, "unknown option #{word}"
    end
  end

  # rsync's grammar: digits with an optional fraction, one suffix letter, and an
  # optional `b`/`B` for a decimal multiplier or `ib`/`iB` for a binary one.
  def test_a_max_alloc_size_is_read_in_rsyncs_grammar
    assert_equal 100 * 1024_i64 * 1024_i64,
      Command.parse(%w[--max-alloc=100M src/ dest]).options.max_alloc
    assert_equal 1_572_864_i64, Command.parse(%w[--max-alloc=1.5M src/ dest]).options.max_alloc
    assert_equal 1_048_576_i64, Command.parse(%w[--max-alloc=1m src/ dest]).options.max_alloc
    assert_equal 1_049_600_i64, Command.parse(%w[--max-alloc=1025k src/ dest]).options.max_alloc
    assert_equal 4_194_304_i64,
      Command.parse(%w[--max-alloc=4MiB src/ dest]).options.max_alloc
  end

  # The spelling the caller used travels with the number, because rsync puts the
  # spelling on the peer's command line rather than the resolved count.
  def test_the_spelling_is_kept_beside_the_number
    options = Command.parse(%w[--max-alloc=100M src/ dest]).options

    assert_equal "100M", options.max_alloc_arg
  end

  # Zero is rsync's "no limit", which its own minimum check lets through.
  def test_zero_means_no_limit
    options = Command.parse(%w[--max-alloc=0 src/ dest]).options

    assert_equal 0_i64, options.max_alloc
    assert_equal "0", options.max_alloc_arg
  end

  # The refusals are rsync's own words, measured off 3.5.0: a value below one
  # mebibyte, a word that is not a size, and a size past what a 64-bit count
  # holds. Each is the caller's command line, so each exits 1 before a peer is
  # spawned.
  def test_a_too_small_max_alloc_is_refused_in_rsyncs_words
    error = assert_raises(UsageError) { Command.parse(%w[--max-alloc=1 src/ dest]) }

    assert_includes error.message.to_s, "is too small"
    assert_includes error.message.to_s, "1.00M"
  end

  def test_a_word_that_is_not_a_max_alloc_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--max-alloc=abc src/ dest]) }

    assert_includes error.message.to_s, "--max-alloc=abc is invalid"
  end

  def test_an_oversized_max_alloc_is_refused
    error = assert_raises(UsageError) do
      Command.parse(%w[--max-alloc=999999999999999999999 src/ dest])
    end

    assert_includes error.message.to_s, "is too large"
  end

  def test_the_file_writing_switches_cluster
    options = Command.parse(%w[-a --fsync src/ dest]).options

    assert options.recursive
    assert options.fsync
  end
end
