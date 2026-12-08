require "./spec_helper"

# The Phase 1b check: push and pull against stock rsync on a real machine over
# ssh. It runs only when the operator names a host, because no host is
# available to a plain checkout; `spec/support/local_sshd.sh` in the ssh shard
# stands one up in a container when there is none at hand.
#
# `sh spec/support/local_sshd.sh` does not exist here, so this spec points at
# the ssh shard's copy if it is a sibling, and skips when nothing is named.
class RealSSHTest < Minitest::Test
  include CLIHelpers

  def test_push_and_pull_over_a_real_ssh
    host = ENV["OPENRSYNC_SSH_HOST"]?
    skip "set OPENRSYNC_SSH_HOST (and optionally OPENRSYNC_SSH_PATH) to run" unless host

    port = ENV["OPENRSYNC_SSH_PORT"]?
    identity = ENV["OPENRSYNC_SSH_IDENTITY"]?
    base = ENV["OPENRSYNC_SSH_PATH"]? || "/tmp"
    words = ["ssh"]
    words += ["-p", port] if port
    words += ["-i", identity] if identity
    words += ["-o", "StrictHostKeyChecking=accept-new"]
    words += ["-o", "IdentitiesOnly=yes"] if identity
    remote_shell = words.join(' ')

    remote = File.join(base, "openrsync-cli-#{Random::Secure.hex(4)}")
    root = File.join(Dir.tempdir, "openrsync-cli-#{Random::Secure.hex(4)}")
    source = File.join(root, "source")
    pulled = File.join(root, "pulled")

    begin
      build_fixture(source)
      Dir.mkdir_p(pulled)

      status, _, diagnostics = run_cli(
        ["-a", "-e", remote_shell, "#{source}/", "#{host}:#{remote}"])
      assert_equal 0, status, diagnostics

      status, _, diagnostics = run_cli(
        ["-a", "-e", remote_shell, "#{host}:#{remote}/", pulled])
      assert_equal 0, status, diagnostics

      assert_equal contents(source), contents(pulled)
    ensure
      FileUtils.rm_rf(root)
      cleanup_remote(words, host, remote)
    end
  end

  # Paths and contents only: a real host's filesystem is free to disagree with
  # this one about permissions, and the check is about the transport.
  private def contents(root : String) : Hash(String, String)
    prefix = root.ends_with?("/") ? root : "#{root}/"
    entries = {} of String => String
    hidden = File::MatchOptions.glob_default | File::MatchOptions::DotFiles
    Dir.glob("#{prefix}**/*", match: hidden).sort!.each do |path|
      relative = path[prefix.size..]
      entries[relative] =
        if File.symlink?(path)
          "link:#{File.readlink(path)}"
        elsif File.directory?(path)
          "dir"
        else
          "file:#{File.read(path)}"
        end
    end
    entries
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

  # Best effort: a host that refuses the cleanup is not a test failure. The
  # path is a remote word, so it is single-quoted for the remote login shell.
  private def cleanup_remote(words : Array(String), host : String, path : String) : Nil
    quoted = "'#{path.gsub("'", "'\\''")}'"
    ::Process.run(words.first, words[1..] + [host, "rm", "-rf", quoted],
      output: ::Process::Redirect::Close, error: ::Process::Redirect::Close)
  rescue
    nil
  end
end
