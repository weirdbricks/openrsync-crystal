require "./spec_helper"

# The attribute switches against a real stock `rsync --server`: what `-X` moves
# beside a file's bytes, what an `x` filter rule keeps out of that traffic, what
# `-A` carries, and what `--fake-super` stores of a metadata it may not apply.
# The peer is stock rsync through the same stand-in the other interop specs use.
class AttributeInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  def test_a_push_carries_a_user_attribute
    with_trees do |source, dest, program|
      set_attribute(File.join(source, "hello.txt"), "user.cli.mark", "kept")

      status, _, diagnostics = run_cli(
        ["-a", "-X", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "kept", attribute(File.join(dest, "hello.txt"), "user.cli.mark")
    end
  end

  def test_a_pull_carries_a_user_attribute
    with_trees do |source, dest, program|
      set_attribute(File.join(source, "hello.txt"), "user.cli.mark", "kept")

      status, _, diagnostics = run_cli(
        ["-a", "-X", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_equal "kept", attribute(File.join(dest, "hello.txt"), "user.cli.mark")
    end
  end

  # The control: without `-X` the attribute stays behind, which is what makes
  # the two runs above a measurement of the switch rather than of the host.
  def test_a_transfer_without_xattrs_leaves_the_attribute_behind
    with_trees do |source, dest, program|
      set_attribute(File.join(source, "hello.txt"), "user.cli.mark", "kept")

      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_nil attribute(File.join(dest, "hello.txt"), "user.cli.mark")
    end
  end

  # An `x` filter rule is the caller's own namespace policy: the name it hides
  # is neither sent nor applied, while a name it says nothing about travels as
  # it always does.
  def test_an_xattr_filter_rule_keeps_one_name_out_of_the_transfer
    with_trees do |source, dest, program|
      file = File.join(source, "hello.txt")
      set_attributes(file, {"user.cli.mark" => "kept", "user.cli.skip" => "dropped"})

      status, _, diagnostics = run_cli(
        ["-a", "-X", "-f", "-x user.cli.skip", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "kept", attribute(File.join(dest, "hello.txt"), "user.cli.mark")
      assert_nil attribute(File.join(dest, "hello.txt"), "user.cli.skip")
    end
  end

  # `-A` carries the access control list itself, which is a `system.` attribute
  # this side may only write when the option asks for it.
  def test_a_pull_carries_an_access_control_list
    with_trees do |source, dest, program|
      file = File.join(source, "hello.txt")
      acl = sample_acl(file)
      skip "this file system keeps no POSIX ACLs" if acl.nil?

      status, _, diagnostics = run_cli(
        ["-a", "-A", "--protocol=30", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      carried = Core::Acls.fetch_path(File.join(dest, "hello.txt"))
      refute_nil carried
      assert_equal acl, carried
    end
  end

  # `--fake-super` describes the metadata a `user.rsync.%stat` attribute holds
  # in place of the file's own, which is what makes a backup taken by a plain
  # user readable as the tree it came from. Stock rsync 3.5.0 keeps the switch
  # off its peer's command line, so the peer applies what it is told: the sink
  # takes the stored mode, not the source's.
  def test_a_fake_super_push_describes_the_stored_metadata
    with_trees do |source, dest, program|
      file = File.join(source, "hello.txt")
      File.chmod(file, 0o644)
      info = File.info(file)
      stored = Core::Xattrs::Stat.new(
        mode: 0o100600_u32, uid: info.owner_id.to_u32, gid: info.group_id.to_u32)
      assert Core::Xattrs.write_stat(file, stored), "could not store a stat"

      status, _, diagnostics = run_cli(
        ["-a", "--fake-super", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal 0o600, mode(File.join(dest, "hello.txt"))
    end
  end

  # The control for the run above: without the switch the file's own mode is
  # what travels, so the stored stat changes nothing.
  def test_a_stored_stat_is_inert_without_fake_super
    with_trees do |source, dest, program|
      file = File.join(source, "hello.txt")
      File.chmod(file, 0o644)
      info = File.info(file)
      stored = Core::Xattrs::Stat.new(
        mode: 0o100600_u32, uid: info.owner_id.to_u32, gid: info.group_id.to_u32)
      Core::Xattrs.write_stat(file, stored)

      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal 0o644, mode(File.join(dest, "hello.txt"))
    end
  end

  # The doubled form travels as the same letter twice, which is how stock rsync
  # spells `-XX` on a peer's command line, so the peer is asked for the
  # copy-all mode rather than for the plain one.
  def test_the_peer_is_asked_for_the_doubled_form
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-XX", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "-X -X"
      end
    end
  end

  # A refused combination never reaches a peer: the sink stays exactly as it
  # was and nothing but the diagnostic is produced.
  def test_a_refused_pair_spawns_nothing
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "-XX", "--fake-super", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_empty output
      assert_includes diagnostics, "--fake-super conflicts with -XX"
      assert_empty Dir.children(dest)
    end
  end

  private def set_attribute(path : String, name : String, value : String) : Nil
    set_attributes(path, {name => value})
  end

  # One call for a whole set: `apply_path` removes every name it was not handed,
  # so two attributes have to be written together.
  private def set_attributes(path : String, values : Hash(String, String)) : Nil
    items = values.map { |name, value| Core::Xattr.for_wire(name, value.to_slice) }
    failures = Core::Xattrs.apply_path(path, items, Core::Xattrs::Policy.new)

    assert_equal 0, failures, "could not set #{values.keys} on #{path}"
  end

  private def mode(path : String) : UInt32
    File.info(path).permissions.value.to_u32 & 0o777
  end

  private def attribute(path : String, name : String) : String?
    Core::Xattrs.value_at(path, name).try { |bytes| String.new(bytes) }
  end

  # A file with one named entry in its access ACL, or nil when this file system
  # will not keep one: the fixture, not the transfer, is what decides that.
  private def sample_acl(path : String) : Core::Acl?
    mode = (File.info(path).permissions.value & 0o777).to_u32
    acl = Core::Acl.new(
      user_obj: 0o6_u8, group_obj: 0o4_u8, mask_obj: 0o6_u8, other_obj: 0o4_u8,
      names: [Core::Acl::Named.new(65_534_u32, 0o4_u8, true)])
    return unless Core::Acls.apply_path(path, acl, mode)

    Core::Acls.fetch_path(path)
  end

  # Points the stand-in at a log file for one run, so the remote command line
  # it was handed can be read back.
  private def peer_argv(&)
    root = scratch_root
    log = File.join(root, "argv.log")
    File.write(log, "")
    previous = ENV["OPENRSYNC_CLI_ARGV"]?
    ENV["OPENRSYNC_CLI_ARGV"] = log
    begin
      yield log
    ensure
      previous ? (ENV["OPENRSYNC_CLI_ARGV"] = previous) : ENV.delete("OPENRSYNC_CLI_ARGV")
      FileUtils.rm_rf(root)
    end
  end
end
