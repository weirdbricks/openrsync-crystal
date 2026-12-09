require "./spec_helper"

# `--checksum-choice=NAME` and its `--cc` alias: one digest named by the caller
# for both ends, which travels on the peer's command line so neither side sends
# a name list.
#
# The names are rsync's own menu (`xxh128 xxh3 xxh64 md5 md4`), read through the
# core's parser so a spelling means the same thing on both sides of a transfer.
# A name this port has no digest for is refused by name rather than replaced by
# the protocol default, because the peer would then verify bytes against a
# digest this side never computed.
class ChecksumOptionTest < Minitest::Test
  include CLIHelpers

  def test_every_name_in_the_menu_is_carried
    expected = {
      "xxh128" => Core::Checksum::Algorithm::XXH128,
      "xxh3"   => Core::Checksum::Algorithm::XXH3,
      "xxh64"  => Core::Checksum::Algorithm::XXH64,
      "md5"    => Core::Checksum::Algorithm::MD5,
      "md4"    => Core::Checksum::Algorithm::MD4,
    }

    expected.each do |name, algorithm|
      %W(--checksum-choice=#{name} --cc=#{name}).each do |word|
        command = Command.parse(["-a", word, "src/", "dest"])

        assert_equal algorithm, command.checksum_choice, word
        assert_equal algorithm, command.options.checksum_choice, word
      end
    end
  end

  # rsync takes the value in a following word as well, and the menu is
  # case-insensitive there (measured: `--cc=XXH64` is forwarded and honoured).
  def test_the_name_is_read_from_the_next_word_and_ignores_case
    command = Command.parse(%w[-a --checksum-choice XXH64 src/ dest])

    assert_equal Core::Checksum::Algorithm::XXH64, command.checksum_choice
    assert_equal ["src/", "dest"], command.operands
  end

  # rsync's own alias for `xxh64`, which the core's parser knows too.
  def test_the_xxhash_alias_is_the_same_digest
    command = Command.parse(%w[-a --cc=xxhash src/ dest])

    assert_equal Core::Checksum::Algorithm::XXH64, command.checksum_choice
  end

  # `auto` is rsync's spelling of "let the name lists pick", which is the state
  # a run with no name is already in. Measured against stock rsync 3.5.0: it
  # writes nothing for it on the peer's command line.
  def test_auto_leaves_the_lists_to_decide
    command = Command.parse(%w[-a --cc=auto src/ dest])

    assert_nil command.checksum_choice
    assert_nil command.options.checksum_choice
  end

  def test_a_name_this_port_has_no_digest_for_is_refused
    error = assert_raises(UsageError) do
      Command.parse(%w[-a --checksum-choice=bogus src/ dest])
    end

    assert_includes error.message.to_s, "--checksum-choice"
    assert_includes error.message.to_s, "\"bogus\""
    %w[xxh128 xxh3 xxh64 md5 md4].each do |name|
      assert_includes error.message.to_s, name
    end
  end

  # rsync's comma form names the transfer digest and the `--checksum` digest
  # apart (`--cc=xxh64,md5`). This port has one digest for both, so the pair is
  # refused with that reason rather than half-honoured.
  def test_the_two_digest_form_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["-a", "--cc=xxh64,md5", "src/", "dest"])
    end

    assert_includes error.message.to_s, "\"xxh64,md5\""
    assert_includes error.message.to_s, "one for both"
  end

  def test_a_refused_name_is_a_syntax_error_status
    status, output, diagnostics = run_cli(%w[-a --cc=bogus src/ dest])

    assert_equal 1, status
    assert_empty output
    assert_includes diagnostics, "is not a digest this port has"
  end
end
