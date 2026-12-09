require "minitest/autorun"
require "file_utils"
require "../src/openrsync_crystal"

# Shorthands for the specs. The shard lexically names the core `Core` and the
# ssh record `SshOptions`; aliases here give a spec the same names at the top
# level, where minitest's classes live.
alias Core = OpenRsyncCrystalCore
alias SshOptions = OpenRsyncCrystalSsh::Options
alias UsageError = OpenRsyncCrystal::UsageError
alias Endpoint = OpenRsyncCrystal::Endpoint
alias Command = OpenRsyncCrystal::Command
alias CLI = OpenRsyncCrystal::CLI

# Runs the command in process with its two streams captured: the CLI takes its
# output as arguments, so a spec never has to redirect a real terminal.
module CLIHelpers
  private def run_cli(words : Array(String)) : {Int32, String, String}
    output = IO::Memory.new
    diagnostics = IO::Memory.new
    status = CLI.run(words, output, diagnostics)
    {status, output.to_s, diagnostics.to_s}
  end
end

# Tree comparison shared by the interop specs: a transfer is checked by looking
# at what the sink holds, not at what either side claimed.
module TreeAssertions
  private def assert_same_tree(expected : String, actual : String) : Nil
    assert_equal tree(expected), tree(actual)
  end

  # Paths, contents, symlink targets, permission bits and file mtimes, which
  # only match when both sides preserved them.
  private def tree(root : String) : Hash(String, String)
    entries = {} of String => String
    prefix = root.ends_with?("/") ? root : "#{root}/"

    hidden = File::MatchOptions.glob_default | File::MatchOptions::DotFiles
    Dir.glob("#{prefix}**/*", match: hidden).sort!.each do |path|
      relative = path[prefix.size..]
      entries[relative] =
        if File.symlink?(path)
          "link:#{File.readlink(path)}"
        elsif File.directory?(path)
          "dir:#{perms(path)}"
        else
          info = File.info(path)
          "file:#{perms(path)}:#{info.modification_time.to_unix}:#{File.read(path)}"
        end
    end

    entries
  end

  private def perms(path : String) : String
    (File.info(path).permissions.value & 0o777).to_s(8)
  end
end

# The fixtures and the fake remote shell every interop spec needs: a source
# tree with a file, an empty file, a nested tree and a symlink, a sink, and a
# stand-in for ssh that joins the remote words with spaces and hands them to a
# shell — which is exactly what ssh does with a remote command, so the peer
# really is a stock `rsync --server`.
module InteropTrees
  # The stand-in runs as `<program> <host> <remote words...>`, so the host is
  # `$1` and the rest is the command a remote login shell would run. Each run
  # appends that command to `$OPENRSYNC_CLI_ARGV` when the variable is set, so a
  # spec can assert on what the peer was told as well as on what it did.
  STAND_IN = "#!/bin/sh\nhost=\"$1\"; shift\n" \
             "if [ -n \"$OPENRSYNC_CLI_ARGV\" ]; then printf '%s\\n' \"$*\" >> \"$OPENRSYNC_CLI_ARGV\"; fi\n" \
             "exec /bin/sh -c \"$*\"\n"

  # One scratch root per test, removed afterwards: the source, the sink and the
  # stand-in share it so a failed transfer leaves nothing behind. *body* is the
  # stand-in's script, so a spec that has to watch the connection asks for
  # `WIRE_STAND_IN` instead of the plain one.
  private def with_trees(body : String = STAND_IN, &)
    root = scratch_root
    source = File.join(root, "source")
    dest = File.join(root, "dest")
    Dir.mkdir_p(source)
    Dir.mkdir_p(dest)
    build_fixture(source)
    program = script(root, body)

    begin
      yield source, dest, program
    ensure
      FileUtils.rm_rf(root)
    end
  end

  # Points the stand-in at a log file for one run, so the remote command line it
  # was handed can be read back: what the peer was told is part of what a
  # switch means.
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

  # A stand-in that also keeps the first words the client writes on the
  # connection, which is where `--secluded-args` puts everything the remote
  # command line gave up. It reads exactly as many bytes as the spec expects to
  # find, records them, and then puts them back in front of the rest of the
  # stream, so the peer it runs still sees the whole connection and the transfer
  # still happens: one run proves both what travelled and that it worked.
  WIRE_STAND_IN = STAND_IN.sub(
    "exec /bin/sh -c \"$*\"\n",
    "timeout 2 dd bs=1 count=\"$OPENRSYNC_CLI_WIRE_BYTES\" " \
    "of=\"$OPENRSYNC_CLI_WIRE\" 2>/dev/null\n" \
    "{ cat \"$OPENRSYNC_CLI_WIRE\"; cat; } | exec /bin/sh -c \"$*\"\n")

  # Points the wire-recording stand-in (`with_trees(WIRE_STAND_IN)`) at a log and
  # a wire file for one run. *expected* is the word list the spec believes
  # travels before the version banner; its own length is what the stand-in reads,
  # so the bytes asserted on are the bytes asked for.
  private def peer_wire(expected : Array(String), &)
    root = scratch_root
    wire = File.join(root, "wire.bin")
    log = File.join(root, "argv.log")
    File.write(log, "")
    File.write(wire, "")
    frame = expected.map { |word| "#{word}\0" }.join + "\0"
    settings = {
      "OPENRSYNC_CLI_ARGV"       => log,
      "OPENRSYNC_CLI_WIRE"       => wire,
      "OPENRSYNC_CLI_WIRE_BYTES" => frame.bytesize.to_s,
    }
    previous = settings.keys.map { |key| {key, ENV[key]?} }
    settings.each { |key, value| ENV[key] = value }
    begin
      yield wire, log
    ensure
      previous.each do |key, value|
        value ? (ENV[key] = value) : ENV.delete(key)
      end
      FileUtils.rm_rf(root)
    end
  end

  # A scratch root without the fixture, for a spec that needs its own shape.
  private def scratch_root : String
    root = File.join(Dir.tempdir, "openrsync-cli-#{Random::Secure.hex(4)}")
    Dir.mkdir_p(root)
    root
  end

  private def script(root : String, body : String) : String
    path = File.join(root, "stand-in-#{Random::Secure.hex(3)}")
    File.write(path, body)
    File.chmod(path, 0o755)
    path
  end

  private def build_fixture(root : String) : Nil
    {
      "hello.txt"         => "hello\n",
      "empty.txt"         => "",
      "sub/nested.txt"    => "nested line\n" * 64,
      "sub/deep/more.txt" => "deeper\n" * 32,
    }.each do |name, text|
      path = File.join(root, name)
      Dir.mkdir_p(File.dirname(path))
      File.write(path, text)
    end
    File.symlink("hello.txt", File.join(root, "hello.link"))
  end
end
