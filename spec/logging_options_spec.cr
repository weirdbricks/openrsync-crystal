require "./spec_helper"

# `--out-format`, `--log-file` and `--log-file-format`: the two formats are read
# at parse time, so a format this port cannot fill is refused by name before a
# peer is spawned, and the log's own name is checked the same way.
class LoggingOptionsTest < Minitest::Test
  def test_a_flagless_line_names_no_output
    command = Command.parse(%w[src/ dest])

    assert_nil command.options.out_format
    assert_nil command.options.log_file
    assert_nil command.options.log_format
  end

  def test_the_out_format_reaches_the_options_record
    options = Command.parse(["--out-format", "%i %n", "src/", "dest"]).options

    assert_equal "%i %n", options.out_format
  end

  def test_the_log_file_and_its_format_reach_the_options_record
    options = Command.parse(
      ["--log-file=/tmp/x.log", "--log-file-format=%o %n", "src/", "dest"]).options

    assert_equal "/tmp/x.log", options.log_file
    assert_equal "%o %n", options.log_format
  end

  # Every escape the core can fill is accepted, and `%%` is one of them.
  def test_every_escape_the_port_fills_is_accepted
    options = Command.parse(
      ["--out-format", "%i %n %L %l %M %o %p %t %B %%", "src/", "dest"]).options

    assert_equal "%i %n %L %l %M %o %p %t %B %%", options.out_format
  end

  # A format holding an escape this port cannot fill would print less than the
  # caller asked for, so it is refused by name — with the option, the escape and
  # the list of ones that do work. Stock rsync 3.5.0 drops an unknown escape
  # silently instead, which is the divergence this refusal is for.
  def test_an_escape_the_port_cannot_fill_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--out-format", "%q %n", "src/", "dest"])
    end

    assert_includes error.message.to_s, "--out-format"
    assert_includes error.message.to_s, "%q"
    assert_includes error.message.to_s, "%i %n"
  end

  def test_a_format_that_ends_in_a_lone_percent_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--out-format", "name %", "src/", "dest"])
    end

    assert_includes error.message.to_s, "lone %"
  end

  def test_the_log_file_format_is_validated_too
    error = assert_raises(UsageError) do
      Command.parse(["--log-file-format", "%Z", "src/", "dest"])
    end

    assert_includes error.message.to_s, "--log-file-format"
  end

  # The log file is opened by this side, so an empty name is no name at all and
  # a control byte would reach the open as something other than a path.
  def test_an_empty_log_file_name_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--log-file=", "src/", "dest"])
    end

    assert_includes error.message.to_s, "--log-file needs a file name"
  end

  def test_a_log_file_name_with_a_control_byte_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--log-file=/tmp/a\nb", "src/", "dest"])
    end

    assert_includes error.message.to_s, "control byte"
    assert_includes error.message.to_s, "0x0a"
  end
end
