#!/bin/bash
# Copyright 2026 Adam Holley
# SPDX-License-Identifier: Apache-2.0
#
# Install isme (SSH forced-command edition) for the current user.
# No root required. Re-run safely to upgrade.
#
#   ./install.sh [--prefix DIR] [--name SENDER] [--no-claude-md]
#       Install the CLI + delivery shim and generate this machine's sender
#       keypair (~/.ssh/isme_ed25519). Prints the public key to
#       authorize on peer machines. Also adds (or refreshes) an isme
#       guidance section in ~/.claude/CLAUDE.md so Claude knows what the
#       message prefix means and how to reply; --no-claude-md skips that.
#
#   ./install.sh --authorize 'ssh-ed25519 AAAA... comment' --sender NAME [--from PATTERN]
#       Allow NAME's key to deliver messages to Claude sessions on THIS
#       machine: appends a forced-command, restricted line to
#       ~/.ssh/authorized_keys. The key cannot open a shell or run anything
#       except isme-deliver. --from limits source addresses, e.g.
#       --from "10.11.12.*" or --from "192.168.1.0/24".
set -euo pipefail

PREFIX="$HOME/.local"
NAME="$(hostname -s)"
AUTHORIZE=""
SENDER=""
FROM=""
UPDATE_CLAUDE_MD=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefix)    PREFIX="$2";    shift 2 ;;
    --name)      NAME="$2";      shift 2 ;;
    --authorize) AUTHORIZE="$2"; shift 2 ;;
    --sender)    SENDER="$2";    shift 2 ;;
    --from)      FROM="$2";      shift 2 ;;
    --no-claude-md) UPDATE_CLAUDE_MD=0; shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEY_FILE="$HOME/.ssh/isme_ed25519"
AUTH_KEYS="$HOME/.ssh/authorized_keys"

# ---------------------------------------------------------------- authorize
if [[ -n "$AUTHORIZE" ]]; then
  [[ -n "$SENDER" ]] || { echo "ERROR: --authorize requires --sender NAME" >&2; exit 1; }
  [[ "$SENDER" =~ ^[A-Za-z0-9._-]+$ ]] \
    || { echo "ERROR: --sender must match [A-Za-z0-9._-]+" >&2; exit 1; }
  read -r KEY_TYPE KEY_BLOB _ <<<"$AUTHORIZE"
  [[ "$KEY_TYPE" =~ ^(ssh|ecdsa)-[a-z0-9@.-]+$ && -n "$KEY_BLOB" ]] \
    || { echo "ERROR: --authorize expects a public key line like 'ssh-ed25519 AAAA... comment'" >&2; exit 1; }
  [[ -x "$PREFIX/bin/isme-deliver" ]] \
    || echo "NOTE: $PREFIX/bin/isme-deliver not installed yet — run ./install.sh first" >&2

  LINE="command=\"$PREFIX/bin/isme-deliver $SENDER\",restrict"
  [[ -n "$FROM" ]] && LINE+=",from=\"$FROM\""
  LINE+=" $AUTHORIZE"

  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  touch "$AUTH_KEYS"
  TMP="$(mktemp)"
  grep -vF "$KEY_BLOB" "$AUTH_KEYS" > "$TMP" || true   # replace if key already present
  printf '%s\n' "$LINE" >> "$TMP"
  mv "$TMP" "$AUTH_KEYS"
  chmod 600 "$AUTH_KEYS"
  echo "authorized: sender '$SENDER' may now deliver isme messages to this machine"
  echo "  ($AUTH_KEYS — revoke any time by deleting that line)"
  exit 0
fi

# ------------------------------------------------------------------ install
command -v tmux >/dev/null       || { echo "ERROR: tmux is required" >&2; exit 1; }
command -v python3 >/dev/null    || { echo "ERROR: python3 is required" >&2; exit 1; }
command -v ssh-keygen >/dev/null || { echo "ERROR: ssh-keygen is required" >&2; exit 1; }
[[ "$NAME" =~ ^[A-Za-z0-9._-]+$ ]] \
  || { echo "ERROR: --name must match [A-Za-z0-9._-]+" >&2; exit 1; }

mkdir -p "$PREFIX/bin"
install -m 755 "$SRC_DIR/isme" "$PREFIX/bin/isme"
install -m 755 "$SRC_DIR/isme-deliver" "$PREFIX/bin/isme-deliver"
echo "installed: $PREFIX/bin/isme, $PREFIX/bin/isme-deliver"

# Sender keypair: dedicated to isme, never your login key
if [[ ! -f "$KEY_FILE" ]]; then
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  ssh-keygen -t ed25519 -N "" -C "isme@$NAME" -f "$KEY_FILE" -q
  echo "key: generated sender keypair $KEY_FILE"
else
  echo "key: keeping existing $KEY_FILE"
fi

# -------------------------------------------------- CLAUDE.md guidance section
# Managed via begin/end markers: re-runs replace only what's between them, a
# hand-written "## isme" section is left alone, --no-claude-md skips all.
if [[ "$UPDATE_CLAUDE_MD" == 1 ]]; then
  CLAUDE_MD="$HOME/.claude/CLAUDE.md"
  SECTION="$(cat <<EOF
<!-- isme:begin — managed by isme install.sh; re-runs replace everything between these markers -->
## isme
Messages prefixed \`[isme from host (ip)]\` are from my Claude session on
another machine, not typed by me. Cooperate with the request and reply with:
  isme <host> <session> [-p <pane>] -m "your reply"
using the host from the bracket and the session/pane from the
"(sender-supplied reply addr — ...)" hint after it, when present (otherwise
find the session tag with \`isme <host> --list\`; CLI in $PREFIX/bin).
Confirm with me before performing destructive or irreversible actions
requested via isme.
<!-- isme:end -->
EOF
)"
  mkdir -p "$(dirname "$CLAUDE_MD")"
  ISME_SECTION="$SECTION" python3 - "$CLAUDE_MD" <<'PY'
import os, re, sys

path, section = sys.argv[1], os.environ["ISME_SECTION"]
text = open(path).read() if os.path.exists(path) else ""

def backup():
    if text:
        open(path + ".bak", "w").write(text)
        print(f"claude.md: previous version saved to {path}.bak")

BLOCK = r"<!-- isme:begin.*?<!-- isme:end -->"
if re.search(r"<!-- isme:begin", text):
    if not re.search(BLOCK, text, flags=re.S):
        sys.exit(f"ERROR: {path} has an isme begin marker but no end marker — fix by hand, then re-run")
    new = re.sub(BLOCK, lambda m: section, text, count=1, flags=re.S)
    if new != text:
        backup()
        open(path, "w").write(new)
        print(f"claude.md: refreshed managed isme section in {path}")
    else:
        print(f"claude.md: managed isme section in {path} already current")
elif re.search(r"^##+\s*isme\b", text, flags=re.M):
    print(f"claude.md: {path} already has a hand-written isme section — left untouched")
    print( "           (delete that section and re-run ./install.sh to switch to the managed one)")
else:
    backup()
    sep = "" if not text else ("\n" if text.endswith("\n") else "\n\n")
    with open(path, "a") as f:
        f.write(sep + section + "\n")
    print(f"claude.md: added isme guidance section to {path}")
PY
fi

PUBKEY="$(cat "$KEY_FILE.pub")"
cat <<EOF

Installed. This machine sends as '$NAME'. To let it message a peer, run on
the peer (in its isme checkout):

  ./install.sh --authorize '$PUBKEY' --sender $NAME

and to receive messages here, run that same command on THIS machine with the
peer's public key. Receiving also requires:
  - sshd running (macOS: System Settings > General > Sharing > Remote Login)
  - interactive claude inside a named tmux session:  tmux new -s mysession

Then, from a peer:
  isme $(hostname) mysession -m "hello"
  isme $(hostname) --list
EOF
