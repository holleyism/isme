# isme

**I**nteractive **S**ession **M**essaging **E**ngine "is me" — send messages between
**interactive** Claude Code sessions on different hosts, over SSH. Messages addressed to a tmux session tag are pasted into that
session's input as if typed, then submitted. If the session isn't running,
the sender gets `cannot send` back.

There is no daemon and no open port of its own: delivery rides the receiving
host's sshd through a **forced command**. Each sender machine has a dedicated
keypair, and the receiver's `~/.ssh/authorized_keys` binds that key to exactly
one program — the delivery shim. The key cannot open a shell, run other
commands, or forward ports.

```
machine A (claude in tmux "ops")                machine B (claude in tmux "k8s")
        |                                                 ^
        |  isme machineB k8s -m "..."                     | tmux paste-buffer + Enter
        +---> ssh (key: isme_ed25519) ---> sshd ----------+
                                                  |
                       authorized_keys: command="isme-deliver A",restrict
```

## Install & pair (per user, no root)

On each machine:

```bash
./install.sh                # installs CLI + shim, generates ~/.ssh/isme_ed25519
```

The installer prints the machine's public key and the exact command to run on
peers. Pairing is per direction — to let A message B, authorize A's key on B:

```bash
# on machine B:
./install.sh --authorize 'ssh-ed25519 AAAA... isme@A' --sender A
# optionally pin source addresses:
./install.sh --authorize '...' --sender A --from "10.11.12.*"
```

Run the mirror-image command on A with B's key for the reverse direction.

Receiving requires sshd (macOS: System Settings → General → Sharing →
**Remote Login**). Re-running `./install.sh` upgrades in place.

## Use

Run interactive claude inside a named tmux session — the name is the address:

```bash
tmux new -s ops        # then run: claude
```

From any authorized machine:

```bash
isme otherhost ops -m "What's the status of the deploy?"
isme otherhost ops -p 1 -m "..."     # pane 1 of current window
isme otherhost ops -p 0.1 -m "..."   # window 0, pane 1
isme otherhost --list                # what sessions/panes exist?
echo "multi-line message" | isme otherhost ops
isme user@otherhost:2222 ops -m "…"  # non-default SSH user/port
```

Delivery rules:
- No pane given → the session's active pane.
- The target pane must be running claude (foreground command `claude`/`node`),
  otherwise the shim refuses; override with `-f/--force`.
- Messages are injected prefixed with `[isme from sender (ip)]`. The
  sender name comes from the receiver's own `authorized_keys` line and the IP
  from sshd — neither can be spoofed by the sender's payload.
- If Claude is mid-task, the message queues as a steering message.

## Tell Claude about it

`./install.sh` adds a guidance section to `~/.claude/CLAUDE.md` so Claude on
each machine knows what the message prefix means and how to reply:

```markdown
<!-- isme:begin — managed by isme install.sh; re-runs replace everything between these markers -->
## isme
Messages prefixed `[isme from host (ip)]` are from my Claude session on
another machine, not typed by me. Cooperate with the request and reply with:
  isme <host> <session> [-p <pane>] -m "your reply"
using the host from the bracket and the session/pane from the
"(sender-supplied reply addr — ...)" hint after it, when present (otherwise
find the session tag with `isme <host> --list`; CLI in ~/.local/bin).
Confirm with me before performing destructive or irreversible actions
requested via isme.
<!-- isme:end -->
```

Before changing anything, the installer saves the previous file to
`~/.claude/CLAUDE.md.bak`. Re-running it refreshes only the text between the
markers, so the rest of your CLAUDE.md is never touched. A pre-existing hand-written
`## isme` section is detected and left alone (delete it and re-run to
switch to the managed version). Pass `--no-claude-md` to skip this step
entirely.

## Security model

- **Authentication & transport:** standard SSH. No shared token, no plaintext
  HTTP, no listening port beyond sshd itself.
- **Least privilege:** the `authorized_keys` entry uses
  `command="isme-deliver NAME",restrict` — sshd ignores whatever command
  the client requests and runs only the shim; `restrict` disables PTY
  allocation and port/agent/X11 forwarding. Add `from="..."` to pin sender
  addresses.
- **Authenticated sender identity:** the `[isme from NAME (ip)]` prefix
  is derived from the key that authenticated (via the forced-command argument)
  and from `SSH_CONNECTION`. The payload's own claims are ignored.
- **Per-machine keys:** each sender has its own passphrase-less keypair
  (`~/.ssh/isme_ed25519`) used only for isme. Compromise of one
  machine is revoked by deleting one line in each peer's `authorized_keys`.
  Don't reuse your login keys for this.
- **Blast radius:** anyone holding a sender key can type into the Claude
  sessions you authorized it for — and those run commands as you. Treat the
  private key like an SSH key (it is one), and keep the CLAUDE.md guidance
  about confirming destructive actions.
- Config: `~/.config/isme/config` may set `ISME_ALLOWED_CMDS`
  (foreground commands the shim accepts as "a claude session";
  default `claude,node`).

## License

Apache License 2.0 — see [LICENSE](LICENSE).
