require "./spec_helper"

# `--ignore-missing-args` and `--delete-missing-args`: two switches about a named
# source that is not there. Both are the options record's, and the second one
# implies the first, exactly as rsync's manual says.
class MissingArgsOptionsTest < Minitest::Test
  def test_a_flagless_line_names_no_policy
    options = Command.parse(%w[src/ dest]).options

    refute options.ignore_missing_args
    refute options.delete_missing_args
    refute options.missing_args_ignored?
  end

  def test_ignore_missing_args_is_a_flag
    options = Command.parse(%w[--ignore-missing-args src/ dest]).options

    assert options.ignore_missing_args
    refute options.delete_missing_args
    assert options.missing_args_ignored?
  end

  # "takes the behavior of the (implied) --ignore-missing-args option a step
  # farther" — so the second switch carries the first's effect as well, in the
  # core's own reading of the pair.
  def test_delete_missing_args_implies_ignore_missing_args
    options = Command.parse(%w[--delete-missing-args src/ dest]).options

    assert options.delete_missing_args
    assert options.missing_args_ignored?
  end

  # rsync 3.5.0 generated neither negation (measured: both answer "unknown
  # option"), so neither is accepted here either.
  def test_neither_switch_has_a_negation
    %w[--no-ignore-missing-args --no-delete-missing-args].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }

      assert_includes error.message.to_s, "unknown option #{word}"
    end
  end
end
