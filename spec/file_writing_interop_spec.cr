require "./spec_helper"

# The file-writing and allocation switches against a real stock `rsync
# --server`. What each one changes is the peer's own command line — which end
# writes a file, and what the peer may allocate for a length this side names —
# so the assertion is on the words the peer was handed, measured against what
# rsync 3.5.0 hands its own peer, plus a tree comparison that says the transfer
# still moved everything.
class FileWritingInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # `--fsync` is the receiving side's, so a push asks its peer for it and a pull
  # asks for nothing: the pull's peer sends and never writes a file.
  def test_a_push_asks_for_fsync_and_a_pull_does_not
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--fsync", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--fsync"
      end

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--fsync", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        refute_includes File.read(log), "--fsync"
      end
    end
  end

  # `--preallocate` is the same shape: a receiving peer reserves the space, and
  # a sending peer has nothing to reserve.
  def test_a_push_asks_for_preallocation
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--preallocate", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--preallocate"
      end
    end
  end

  # `--open-noatime` is neither side's own: both ends open files, so the word
  # travels whichever way the transfer runs.
  def test_open_noatime_travels_in_both_directions
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--open-noatime", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--open-noatime"
      end

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--open-noatime", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--open-noatime"
      end
    end
  end

  # `--max-alloc` travels in the spelling the caller used, which is what the
  # peer's own parser reads, and the transfer is unaffected by the ceiling.
  def test_a_max_alloc_ceiling_reaches_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--max-alloc=100M", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--max-alloc=100M"
      end
    end
  end

  # rsync's own rule: a ceiling equal to the default is not forwarded, because
  # the peer already applies it, and an older peer that does not know the option
  # then never hears it.
  def test_the_default_ceiling_is_not_forwarded
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--max-alloc=1G", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        refute_includes File.read(log), "--max-alloc"
      end
    end
  end

  # A refused value never reaches a peer, and the sink stays as it was.
  def test_a_refused_ceiling_spawns_nothing
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--max-alloc=1", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_empty output
      assert_includes diagnostics, "is too small"
      assert_empty Dir.children(dest)
    end
  end
end
