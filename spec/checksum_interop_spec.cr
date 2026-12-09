require "./spec_helper"

# A named `--checksum-choice` against a real stock `rsync --server`.
#
# The effect is invisible in the tree — both ends simply agree on a digest
# instead of trading name lists — so it is measured where it does show: on the
# peer's command line, and in a transfer that only succeeds if both ends
# computed the same digest over the same bytes.
#
# Stock rsync 3.5.0 writes `--checksum-choice=xxh64` as one word; this port's
# core writes the option and its value as two, which is the form rsync's own
# `server_options()` uses for a value that must not be read as a path, and a
# stock server reads both (measured: it accepts `--checksum-choice xxh64` on its
# own command line and runs the transfer).
class ChecksumInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  def test_a_named_digest_travels_to_a_receiving_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--checksum-choice=xxh64", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--checksum-choice xxh64"
      end
    end
  end

  # A pull's peer is the sender, and it hashes the bytes it sends, so it has to
  # know the digest too: stock rsync 3.5.0 writes the option on a sender's
  # command line as well (measured).
  def test_a_named_digest_travels_to_a_sending_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--cc=md4", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--checksum-choice md4"
      end
    end
  end

  # `-c` asks for a whole-file digest per entry, which is the digest the two
  # ends just named: a run that agrees on the word but not on the algorithm
  # fails here with a verification error rather than moving the tree. So a green
  # transfer with the option present is what says both ends used it.
  def test_the_named_digest_is_the_one_both_ends_compute
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-c", "--cc=xxh3", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--checksum-choice xxh3"
      end
    end
  end

  # A digest named below protocol 30 is still the digest both ends use: stock
  # rsync 3.5.0 forwards it at 27 as well (measured) and honours it, so a
  # transfer that succeeds there is the proof this port's eight-byte xxh64
  # digests matched a stock server's rather than desynchronising the list.
  def test_a_named_digest_is_honoured_below_the_negotiating_protocol
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--cc=xxh64", "--protocol=27", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--checksum-choice xxh64"
      end
    end
  end

  # `auto` means "let the name lists pick", which is what a run with no name
  # already does: stock rsync 3.5.0 writes nothing on the peer's command line
  # for it (measured), and neither does this port.
  def test_auto_writes_nothing_on_the_peers_command_line
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--cc=auto", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_includes File.read(log), "--checksum-choice"
      end
    end
  end

  # A name this port has no digest for never reaches a peer: the caller is told
  # what the menu is, nothing is spawned and the sink stays as it was.
  def test_a_refused_digest_spawns_nothing
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, output, diagnostics = run_cli(
          ["-a", "--checksum-choice=sha256", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 1, status
        assert_empty output
        assert_includes diagnostics, "is not a digest this port has"
        assert_empty File.read(log)
        assert_empty Dir.children(dest)
      end
    end
  end
end
