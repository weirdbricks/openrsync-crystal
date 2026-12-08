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
