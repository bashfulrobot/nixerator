#!/usr/bin/env bash
# One-time setup of the op-sa gopass store (the 1Password service-account
# token for op-sa / op-sa-task). Run on qbert, by Dustin, after the rebuild
# that enables apps.cli.op-sa on qbert and srv.
#
# What it builds:
#   - a passphrase-less GPG key "op-sa automation", on qbert and srv only
#     (never the Mac, never in any git repo)
#   - a bare repo on srv: ~/git/op-sa-store.git (no GitHub)
#   - a gopass store mounted as `op-sa` on qbert (writer, pushes to srv) and
#     srv (reader, fast-forwarded by the op-sa-pull timer)
#
# It never prints a secret. The token itself is inserted afterwards, see the
# last lines it prints. Safe to re-run: each step skips what exists.
set -euo pipefail

SRV="${OP_SA_SRV:-srv}"
UID_NAME="op-sa automation"
MOUNT="op-sa"
STORE_REL=".local/share/gopass/stores/op-sa"
BARE_REL="git/op-sa-store.git"
STORE="$HOME/$STORE_REL"

say() { printf '==> %s\n' "$*"; }

[[ "$(hostname -s)" == qbert ]] || {
  echo "run this on qbert" >&2
  exit 1
}

# 0. The token was first inserted into secauto as op-sa/credential, which syncs
#    to the Mac. Remove it from secauto before the mount shadows the name.
if ! gopass mounts 2>/dev/null | grep -q "$MOUNT"; then
  if gopass ls --flat 2>/dev/null | grep -qx 'op-sa/credential'; then
    say "removing op-sa/credential from secauto (it synced to the Mac)"
    gopass rm -f op-sa/credential
    gopass sync >/dev/null
  fi
fi

# 1. GPG key, passphrase-less like secauto's, so reads need no prompt.
if ! gpg --list-secret-keys "$UID_NAME" >/dev/null 2>&1; then
  say "generating GPG key '$UID_NAME'"
  gpg --batch --pinentry-mode loopback --passphrase '' \
    --quick-gen-key "$UID_NAME" future-default default never
fi
FPR="$(gpg --list-secret-keys --with-colons "$UID_NAME" | awk -F: '/^fpr:/ {print $10; exit}')"
say "key fingerprint $FPR"

# 2. Bare repo on srv.
say "bare repo on $SRV:~/$BARE_REL"
# shellcheck disable=SC2087 # client-side expansion of the paths is intended
ssh "$SRV" bash -s <<EOF
set -euo pipefail
[[ -d "\$HOME/$BARE_REL" ]] || git init --quiet --bare --initial-branch=main "\$HOME/$BARE_REL"
EOF

# 3. Store on qbert, pushed to srv.
if ! gopass mounts 2>/dev/null | grep -q "$MOUNT"; then
  say "creating gopass store '$MOUNT' at ~/$STORE_REL"
  gopass init --store "$MOUNT" --path "$STORE" --crypto gpg --storage gitfs "$FPR"
fi
if ! git -C "$STORE" remote get-url origin >/dev/null 2>&1; then
  git -C "$STORE" remote add origin "$SRV:$BARE_REL"
fi
git -C "$STORE" push --quiet -u origin HEAD:main

# 4. Key on srv: streamed, never written to disk here.
if ! ssh "$SRV" gpg --list-secret-keys "$FPR" >/dev/null 2>&1; then
  say "importing the key on $SRV"
  gpg --batch --pinentry-mode loopback --passphrase '' --export-secret-keys "$FPR" |
    ssh "$SRV" gpg --batch --import 2>/dev/null
  printf '%s:6:\n' "$FPR" | ssh "$SRV" gpg --batch --import-ownertrust 2>/dev/null
fi

# 5. Clone and mount on srv. origin is the local bare path, which op-sa-pull checks.
say "cloning and mounting on $SRV"
# shellcheck disable=SC2087 # client-side expansion of the paths is intended
ssh "$SRV" bash -s <<EOF
set -euo pipefail
[[ -d "\$HOME/$STORE_REL/.git" ]] || git clone --quiet "\$HOME/$BARE_REL" "\$HOME/$STORE_REL"
gopass mounts | grep -q "$MOUNT" || gopass mounts add "$MOUNT" "\$HOME/$STORE_REL"
EOF

cat <<EOF

Done. Next, by hand (Dustin only, never Claude):

  1. Insert the token on qbert, in fish (1Password desktop prompt once):
       set -l t (op read 'op://automation/fgfwkruahkkud4t4gwedf3nh5u/credential'); and test -n "\$t"; and printf '%s' \$t | gopass insert -f op-sa/token >/dev/null; and gopass sync >/dev/null; and echo stored; set -e t
  2. Check without printing it:  op-sa whoami
  3. On srv after the next pull (5 min):  ssh srv op-sa whoami
  4. Recovery copy of the key: save
       gpg --export-secret-keys --armor $FPR
     into a 1Password Document in the Personal vault, then delete any file.
EOF
