require "./spec_helper"

# A directory named somewhere other than beside the file, and the in-place write,
# against a real stock `rsync --server`. Each effect was measured off rsync 3.5.0
# itself: a relative `--backup-dir` is resolved against the destination, an
# in-place write keeps the destination's own inode, and `--partial-dir` is the
# receiving side's, so a push asks for it and a pull keeps it here.
class PathInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # A relative `--backup-dir` hangs off the destination's own directory, so the
  # replaced copy lands in `<dest>/.backup/<name>` — measured against rsync,
  # which puts exactly that there.
  def test_a_relative_backup_dir_is_resolved_against_the_destination
    with_trees do |source, dest, program|
      replaced = File.join(dest, "hello.txt")
      File.write(replaced, "the old copy\n")
      File.utime(Time.utc(2020, 1, 1), Time.utc(2020, 1, 1), replaced)

      status, _, diagnostics = run_cli(
        ["-a", "-b", "--backup-dir=.backup", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "hello\n", File.read(File.join(dest, "hello.txt"))
      assert_equal "the old copy\n", File.read(File.join(dest, ".backup", "hello.txt"))
    end
  end

  # `--inplace` writes into the destination itself, so the name keeps the inode
  # it had; a normal transfer builds a copy elsewhere and renames it into place,
  # which is a different inode. Both are what stock rsync does.
  def test_inplace_keeps_the_destinations_own_inode
    with_trees do |source, dest, program|
      replaced = File.join(dest, "hello.txt")
      File.write(replaced, "the old copy\n")
      File.utime(Time.utc(2020, 1, 1), Time.utc(2020, 1, 1), replaced)
      before = inode(replaced)

      status, _, diagnostics = run_cli(
        ["-a", "--inplace", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "hello\n", File.read(replaced)
      assert_equal before, inode(replaced)
    end
  end

  # The control for the run above: the ordinary path is a fresh inode, which is
  # what makes the inode above a measurement of the switch.
  def test_the_ordinary_path_replaces_the_name_with_a_new_inode
    with_trees do |source, dest, program|
      replaced = File.join(dest, "hello.txt")
      File.write(replaced, "the old copy\n")
      File.utime(Time.utc(2020, 1, 1), Time.utc(2020, 1, 1), replaced)
      before = inode(replaced)

      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      refute_equal before, inode(replaced)
    end
  end

  # `--partial-dir` is the receiving side's, so a push asks its peer for it and
  # the peer resolves it against the file it is writing.
  def test_a_push_asks_for_the_partial_dir
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--partial-dir=.parts", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--partial-dir .parts"
      end
    end
  end

  # A pull keeps the directory here, because its peer sends and never writes: it
  # is this side's own business, which is why nothing about it travels.
  def test_a_pull_keeps_the_partial_dir_to_itself
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--partial-dir=.parts", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_includes File.read(log), "--partial-dir"
      end
    end
  end

  # A `--partial-dir` of the destination's own directory is the plain flag, so
  # the peer is asked for that instead of for a name.
  def test_a_partial_dir_of_the_destination_travels_as_partial
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--partial-dir=.", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--partial "
        refute_includes File.read(log), "--partial-dir"
      end
    end
  end

  # The inode a path holds. Crystal's `File::Info` keeps it private, so the
  # core's own reader is what asks the kernel, which is also what a hard-link
  # group is judged by.
  private def inode(path : String) : Int64
    Core::FileIdentity.of(path).last
  end

  # The pair rsync refuses never reaches a peer, and the sink stays as it was.
  def test_an_in_place_write_with_a_partial_dir_spawns_nothing
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, output, diagnostics = run_cli(
          ["-a", "--inplace", "--partial-dir=.parts", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 1, status
        assert_empty output
        assert_includes diagnostics, "--inplace cannot be used with --partial-dir"
        assert_empty File.read(log)
        assert_empty Dir.children(dest)
      end
    end
  end
end
