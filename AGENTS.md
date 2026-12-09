# AGENTS.md

Guidance for AI agents working in this repository.

## What this project is

`openrsync-crystal` is the rsync-style command for the openrsync Crystal port.
It parses argv, decides which end is remote and which role that makes us, and
drives [`openrsync-crystal-core`][core]'s sender or receiver over
[`openrsync-crystal-ssh`][ssh]. It is one shard of a larger workspace; the plan
lives at `../OPENRSYNC_PLAN.md` and is the source of truth for phases, gates and
scope.

## Hard rules

- **Argv only.** The protocol, the file list, the checksums and the remote
  `rsync --server` command line and its quoting live in the core. The `ssh`
  invocation - its program, `-p`/`-l`/`-i`/`-o` words and stderr handling - lives
  in the ssh shard. Nothing here may build either of them; this shard maps
  switches onto the core's `Options` and the ssh shard's `Options`, and picks
  the direction.
- **The core's `Options` is the vocabulary.** A new switch is a new key in
  `Command::SHORT`/`LONG` and, if it is more than one `Options` field, a body in
  `Command::SETTERS`. Do not add flags by hand somewhere else, and do not
  invent option semantics the core does not implement - refuse them.
- **Refuse, do not silently ignore.** An unimplemented rsync switch is an
  unknown-option error, not a no-op. `-z`, daemon forms (`rsync://`,
  `host::module`), both-ends-remote, mixed remote and local sources, and a push
  with `-i` all have explicit refusals.
- **No local-to-local.** The core is a client: both roles expect a real peer
  that reads the rule list and writes the closing stats, so two of our halves
  cannot talk to each other. Both ends local is refused by name.
- **No `# ameba:disable`, no exclusions.** The hook enforces this.
- **Exit statuses are rsync's.** 0 ok, 1 syntax, 2 protocol, 23 partial, 255
  ssh, anything else passed through from the peer. Keep them in `CLI`.

## Commands

The suite spawns stock `rsync` as the reference peer, so it must be on `PATH`.

```sh
shards install                             # once per clone
make -C lib/ameba                          # builds lib/ameba/bin/ameba, once
crystal run spec/all_spec.cr               # full suite (minitest fork)
crystal run spec/all_spec.cr -- --seed 42  # reproduce a random order
lib/ameba/bin/ameba --no-color             # must be fully clean
crystal tool format --check src spec
shards build                               # bin/openrsync-crystal
```

Tests use `weirdbricks/minitest.cr` (`v1.8.2-weirdbricks.1`, bumped together
with krikri), **not** std `Spec`. minitest registers tests in-process and runs
them from an `at_exit` hook, so a new spec file has to be required from
`spec/all_spec.cr`.

`CLI.run(words, output, diagnostics)` takes both streams, so a spec captures
them with `IO::Memory` and never touches a real terminal.

The real-host check is opt-in:

```sh
OPENRSYNC_SSH_HOST=root@example.org OPENRSYNC_SSH_PORT=2222 \
  OPENRSYNC_SSH_IDENTITY=/path/to/key OPENRSYNC_SSH_PATH=/tmp \
  crystal run spec/all_spec.cr
```

When no remote host is at hand, the ssh shard's
`openrsync-crystal-ssh/spec/support/local_sshd.sh` starts stock rsync and an
sshd in a container on `127.0.0.1` and prints the exports to run the spec with.

## Blocked on the ssh shard

Two options are refused by name rather than carried, because the decision they
make happens inside `openrsync-crystal-ssh`'s transport, which does not expose
it yet:

- `--secluded-args`/`-s` and `--protect-args`: the core builds the secluded word
  list (`ServerArgs.protected_arguments`) and writes it
  (`Handshake.client(arguments:)`), and `ServerArgs.build` takes `protect_args`
  to stop the command line. The shard's `Command.build` and `Transport.connect`
  pass neither, so the letter and the words cannot both be sent.
- `--inc-recursive`: the `i` letter comes from `ServerArgs.build(inc_recurse:)`,
  and honouring it needs `Session.new(inc_recurse_requested:)`. The shard's
  `Transport.connect` builds the session with neither.

The fix is one shard deeper: `Transport.open`/`connect` and `Command.build` need
`protect_args:`/`arguments:` and `inc_recurse:`, and `Session.new` needs
`inc_recurse_requested:` (and, for `--checksum-choice`, `checksum_choice:`).
Until a release of that shard carries them, both switches stay refused with the
reason, and the CLI never asks for a chunked list or a secluded command line.

## Gates

`git config core.hooksPath .githooks` enables the pre-commit hook: ameba over
the whole repo plus a warning-free `crystal build --no-codegen` of
`src/openrsync_crystal.cr` and `spec/all_spec.cr`. No exclusions, no inline
`# ameba:disable`, deprecations included. The hook is bash; Crystal is used for
everything else.

## How the suite reaches a remote end

`spec/transfer_spec.cr` runs a stand-in program through `-e`: it takes the host
in `$1`, shifts it away and hands the remaining words to `/bin/sh -c`, which is
what ssh does with a remote command. The stand-in also lets the specs run a
stock `rsync --server` locally, so push, pull, quoting, rules and
`--files-from` are all checked without a network. `spec/real_ssh_spec.cr` does
the same over a real ssh session when a host is named, and compares trees by
path and content only, because a real host may disagree about permissions.

## Deliberate divergences from the C

- **`-h` is the usage.** openrsync's `-h` prints the usage and rsync's means
  human-readable; this command follows openrsync because it does not implement
  human-readable sizes.
- **`-i` is refused on a push**, and so are `--out-format` and `--log-file`.
  The itemized line is the receiving side's report, and at protocol 27 the core
  has no channel for the peer's log lines, so a push would silently print
  nothing. A format this port cannot fill is refused at parse time as well,
  where stock rsync drops the escape.
- **`-m` raises the default protocol to 29, whichever end prunes.** A stock
  rsync 3.5.0 receiver refuses `--prune-empty-dirs` on its own command line
  below 29, and the version is one number for both ends here, so a `-m` pull
  that named `--protocol=27` is refused even though rsync would let it run its
  own pruning locally. The alternative was a direction-dependent floor, and the
  direction is not known while argv is being read.
- **A directory option that names the destination's own directory is settled
  here.** `--partial-dir=.` is rsync's spelling of "beside the destination",
  which is the plain `--partial`-flag; `--backup-dir=.` (or an empty value) is
  the in-place `name<suffix>` scheme, which needs a `--suffix` because its
  default is empty and the copy would land on the name it replaces. Both were
  measured off stock rsync 3.5.0, which refuses the second pair with
  "--suffix cannot be empty when --backup-dir is the same as the dest dir" and
  exits 1. `--inplace` against a `--partial-dir` is refused here too, so the
  caller gets exit 1 rather than the core's protocol status.
- **`--ignore-missing-args` on a push is answered by the CLI.** A push's
  sources are this machine's paths, and the core's only way to name a missing
  one on the wire is an entry of mode 0 — which is `--delete-missing-args`'s
  deletion request, refused by a stock receiver that was not told to expect it.
  So the name is dropped from the operand list before the list is built (with
  the core's own rule: `lstat`, so a dangling link stays), and a command line
  whose every source is missing spawns nothing and exits 0, as rsync does. A
  pull's sources are the peer's and are left to it.
- **A `--files-from` list this side opens is read by the CLI.** The core takes
  the parsed names; which file they came from is argv's business. A list on the
  *far end* (`:FILE`, `HOST:FILE`) is the opposite: the peer opens it, so the
  CLI hands over a `FilesFrom::Source` and no names at all, and the prefix is
  checked against the transfer's far end here — before anything is spawned —
  because only this side knows which end that is.
- **`-e` is one word here too.** The shell has to quote it, exactly as
  openrsync expects, because the core splits it the same way.
- **`-X` and `-A` raise the default protocol to 30**, and `-z` does too, for
  the reasons above and below. An attribute block is written with the
  byte-reduced integers 30 added, so a run asking for one announces 30 unless
  the caller named a version; a caller that named a lower one is refused by
  name before anything is spawned, where rsync fails mid-handshake with a
  protocol error (measured: `rsync -a -X --protocol=27` exits 2 after the
  server started).
- **`-z` raises the default protocol to 30.** Compression exists only over the
  protocol-30 negotiation or a named method only a protocol-30 rsync knows, so
  a bare `-z` announces 30 rather than 27. A caller that named a lower
  `--protocol` gets a usage error instead of having its choice overruled, and
  every method but `zstd` and `zlibx` is refused by name.
- **`--protocol` takes only what the core speaks (27..33).** rsync accepts
  anything down to 20 and leaves older layouts to code this port does not have;
  a number outside the range is a usage error, refused before ssh is spawned.
  The default stays 27, so a newer version is a caller's explicit choice.

[core]: https://github.com/weirdbricks/openrsync-crystal-core
[ssh]: https://github.com/weirdbricks/openrsync-crystal-ssh
