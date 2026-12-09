require "./spec_helper"

# `--files-from=[HOST:]FILE`: the argument's three shapes, which of them put a
# path on the peer's command line, and the refusals — a daemon name, a remote
# standard input, a control byte and a host prefix that is not the transfer's
# far end.
class NameListOptionsTest < Minitest::Test
  def test_a_plain_path_is_a_list_this_side_opens
    command = Command.parse(["--files-from=list.txt", "src/", "dest"])

    list = name_list(command)
    assert list.origin.local?
    assert_equal "list.txt", list.path
    assert_nil list.host
    assert command.options.files_from
    assert_nil command.options.files_from_source
  end

  def test_a_bare_colon_names_the_far_end
    command = Command.parse(["--files-from=:/srv/list", "src/", "dest"])

    list = name_list(command)
    assert list.remote?
    assert_equal "/srv/list", list.path
    assert_equal "", list.host

    source = command.options.files_from_source
    raise "the far end's list has to reach the options record" if source.nil?
    assert_equal "/srv/list", source.path
  end

  def test_a_host_prefix_names_the_end_that_reads_it
    command = Command.parse(
      ["--files-from=example.org:/srv/list", "src/", "dest"])

    list = name_list(command)
    assert list.remote?
    assert_equal "example.org", list.host
    assert_equal "/srv/list", list.path
  end

  # A colon after a slash is part of the path and not a host prefix, which is
  # rsync's own rule: `./a:b` names a file called `a:b`.
  def test_a_colon_after_a_slash_is_still_a_local_name
    list = name_list(Command.parse(["--files-from=./a:b", "src/", "dest"]))

    assert list.origin.local?
    assert_equal "./a:b", list.path
  end

  # Standard input is a list this side reads, so nothing about a file travels.
  def test_standard_input_is_a_list_this_side_reads
    command = Command.parse(%w[--files-from=- src/ dest])

    assert name_list(command).origin.local?
    assert_equal "-", command.files_from_path
    assert_nil command.options.files_from_source
  end

  def test_no_list_names_nothing
    command = Command.parse(%w[src/ dest])

    assert_nil command.files_from
    assert_nil command.files_from_path
    refute command.options.files_from
  end

  # The three shapes rsync cannot mean are refused by name, with the reason, and
  # the grammar is the core's so the two ends of a transfer read it the same
  # way.
  def test_a_daemon_name_list_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--files-from=rsync://host/module/list", "src/", "dest"])
    end

    assert_includes error.message.to_s, "--files-from"
    assert_includes error.message.to_s, "daemon name list"
  end

  def test_a_daemon_module_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--files-from=host::module/list", "src/", "dest"])
    end

    assert_includes error.message.to_s, "daemon module"
  end

  def test_a_remote_standard_input_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--files-from=example.org:-", "src/", "dest"])
    end

    assert_includes error.message.to_s, "cannot be standard input"
  end

  def test_a_host_prefix_with_no_file_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--files-from=example.org:", "src/", "dest"])
    end

    assert_includes error.message.to_s, "names no file"
  end

  def test_an_empty_name_list_is_refused
    error = assert_raises(UsageError) { Command.parse(["--files-from=", "src/", "dest"]) }

    assert_includes error.message.to_s, "--files-from needs a name"
  end

  # A control byte in the argument would be read by the shell that splits the
  # peer's command line as a separator, so it is refused before anything is
  # built.
  def test_a_control_byte_in_the_argument_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--files-from=/srv/li\nst", "src/", "dest"])
    end

    assert_includes error.message.to_s, "control byte"
  end

  # The list a command named, or a failure: `--files-from` is what these tests
  # are about, so a command without one is a broken test rather than a case.
  private def name_list(command : Command) : Core::FilesFrom::Source
    list = command.files_from
    raise "expected --files-from to name a list" if list.nil?

    list
  end
end
