require "./spec_helper"

# The two switches that would change the *connection* rather than the transfer,
# and that this shard cannot carry yet: `--secluded-args`/`-s` moves the rest of
# the remote command line onto the wire, and `--inc-recursive` asks for a
# chunked file list. Both are decided by the ssh shard's transport, so both are
# refused by name with the reason instead of being accepted and dropped.
#
# The `--no-` forms name the state this port is always in, so they are accepted
# and change nothing — which is also what rsync 3.5.0 does with them.
class ConnectionOptionTest < Minitest::Test
  def test_the_short_spelling_of_secluded_args_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[-as src/ dest]) }

    assert_includes error.message.to_s, "-s is refused"
    assert_includes error.message.to_s, "word list"
  end

  def test_both_long_spellings_of_secluded_args_are_refused
    %w[--secluded-args --protect-args].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }

      assert_includes error.message.to_s, "#{word} is refused"
      assert_includes error.message.to_s, "ssh transport"
    end
  end

  # rsync 3.5.0 accepts `--no-secluded-args` (measured), and the state it names
  # is the one every run here is in, so it is read and changes nothing.
  def test_the_negation_of_secluded_args_changes_nothing
    command = Command.parse(%w[-a --no-secluded-args src/ dest])

    assert command.options.recursive
    assert_equal 27, command.protocol
  end

  def test_inc_recursive_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--inc-recursive src/ dest]) }

    assert_includes error.message.to_s, "--inc-recursive is refused"
    assert_includes error.message.to_s, "chunked file list"
  end

  def test_the_negation_of_inc_recursive_changes_nothing
    command = Command.parse(%w[-a --no-inc-recursive src/ dest])

    assert command.options.recursive
    assert_equal 27, command.protocol
    assert_equal ["src/", "dest"], command.operands
  end

  # `--inc-recurse` is not a rsync spelling at all (measured: "unknown option"),
  # and neither is `--no-inc-recurse`, so neither is invented here.
  def test_the_other_spelling_of_inc_recursive_is_unknown
    error = assert_raises(UsageError) { Command.parse(%w[--no-inc-recurse src/ dest]) }

    assert_includes error.message.to_s, "unknown option --no-inc-recurse"
  end
end
