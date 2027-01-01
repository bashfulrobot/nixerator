# op-sa-sshkey: the SSH key lifecycle for the 1Password `automation` vault, with
# no model in the loop. 1Password is the source, gopass (secauto) the snapshot,
# the file system the rendered copy.
#
#   create    generate a new key in 1Password (asks Dustin when Claude runs it)
#   snapshot  copy a key into gopass on the writer host (asks Dustin)
#   place     render a key to a file, from 1Password or from gopass
#   list      titles and public fingerprints
#
# A private key only ever moves between `op read`, `gopass` and 0600 files: it
# never passes through a variable, stdout or stderr. The output is a status
# word, a path, a gopass entry name, a public fingerprint and, for `create`,
# the public key, all public. Only SSH Key items in the automation vault are
# accepted; every other vault and category is refused.
#
# $OP_SA (op-sa binary) and $GOPASS_WRITER (1 on the host that writes secauto)
# are set by the Nix wrapper.
set -euo pipefail

VAULT="automation"
GOPASS_PREFIX="ssh-keys"

usage() {
  cat >&2 <<'EOF'
usage:
  op-sa-sshkey list                                SSH Key items in automation: title, fingerprint
  op-sa-sshkey create <title> [--rsa]              new ed25519 (or RSA 4096) key in 1Password;
                                                   prints the fingerprint and the public key
  op-sa-sshkey snapshot <item>                     copy it into gopass as ssh-keys/<slug>/ (writer host)
  op-sa-sshkey place [--from gopass] [--replace] <item> <dest>
                                                   write <dest> (0600) and <dest>.pub;
                                                   placed | exists (same key) | differs (left alone)
<dest> must be under $HOME. <item> is the 1Password title or ID; with
--from gopass it is the title, matched by its slug.
EOF
  exit 2
}

# Claude Code's hook asks Dustin before create, snapshot and place --replace.
# pi has no such prompt, and a placed key is a file it can read: list only.
if [[ -n "${PI_CODING_AGENT:-}" && "${1:-}" != list ]]; then
  echo "op-sa-sshkey: only list runs inside pi" >&2
  exit 1
fi

op_sa() {
  env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u PI_CODING_AGENT "$OP_SA" "$@" 2>/dev/null
}

fingerprint_of() { # public key file -> SHA256 fingerprint
  ssh-keygen -l -E sha256 -f "$1" 2>/dev/null | awk '{print $2}'
}

slug() { # same rule as the gopass mirror: lowercase, other characters to -
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}

# Fetch an item's metadata into ITEM_ID / ITEM_TITLE, refusing non-SSH keys.
ssh_item() {
  local meta category
  if ! meta="$(op_sa item get "$1" --vault "$VAULT" --format json)"; then
    echo "missing"
    exit 1
  fi
  category="$(jq -r '.category' <<<"$meta")"
  if [[ "$category" != SSH_KEY ]]; then
    echo "op-sa-sshkey: $1 is not an SSH Key item ($category)" >&2
    exit 1
  fi
  ITEM_ID="$(jq -r '.id' <<<"$meta")"
  ITEM_TITLE="$(jq -r '.title' <<<"$meta")"
}

# Write the private key of ITEM_ID into file $1 (already 0600).
read_private_key() {
  op_sa read "op://$VAULT/$ITEM_ID/private key?ssh-format=openssh" >"$1" && [[ -s "$1" ]]
}

cmd="${1:-}"
[[ -n "$cmd" ]] || usage
shift
umask 077

case "$cmd" in
  list)
    [[ "$#" -eq 0 ]] || usage
    if ! json="$(op_sa item list --vault "$VAULT" --categories "SSH Key" --format json)"; then
      echo "op-sa-sshkey: item list failed" >&2
      exit 1
    fi
    while IFS=$'\t' read -r id title; do
      fp="$(op_sa item get "$id" --vault "$VAULT" --format json |
        jq -r '[(.fields // [])[] | select(.id == "fingerprint" or .label == "fingerprint") | .value][0] // "-"')" || fp="-"
      printf '%s\t%s\n' "$title" "$fp"
    done < <(jq -r '.[] | [.id, .title] | @tsv' <<<"$json")
    ;;

  create)
    [[ "$#" -ge 1 && "$#" -le 2 ]] || usage
    title="$1"
    keytype="ed25519"
    if [[ "${2:-}" == --rsa ]]; then
      keytype="rsa"
    elif [[ -n "${2:-}" ]]; then
      usage
    fi
    if op_sa item get "$title" --vault "$VAULT" --format json >/dev/null; then
      echo "exists $title (not created)"
      exit 1
    fi
    # The create response holds the private key: only the ID leaves jq.
    # stdin is /dev/null: with piped stdin (ssh, a script) op tries to read an item
    # template and refuses SSH Key items.
    # jq's stderr is dropped too: a jq error can quote its input, which holds the key.
    # op's stderr holds an error message, never the key (that is on stdout, which
    # only jq sees), so the first line is safe to show and says why it failed.
    errf="$(mktemp)"
    trap 'rm -f "$errf"' EXIT
    if ! id="$(env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u PI_CODING_AGENT "$OP_SA" item create --category "SSH Key" \
      --vault "$VAULT" --title "$title" --ssh-generate-key "$keytype" --format json 2>"$errf" </dev/null |
      jq -r '.id' 2>/dev/null)" || [[ -z "$id" || "$id" == null ]]; then
      echo "failed: $(head -n 1 "$errf" | cut -c1-200)"
      rm -f "$errf"
      exit 1
    fi
    rm -f "$errf"
    ITEM_ID="$id"
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    if ! read_private_key "$work/key" || ! ssh-keygen -y -P "" -f "$work/key" >"$work/key.pub" 2>/dev/null; then
      echo "created $title, but reading it back failed"
      exit 1
    fi
    echo "created $title $(fingerprint_of "$work/key.pub")"
    cat "$work/key.pub"
    # Reference paths only, so a job can use the new key without reading it.
    echo "ref op://$VAULT/$title/private key"
    echo "ref op://$VAULT/$title/public key"
    ;;

  snapshot)
    [[ "$#" -eq 1 ]] || usage
    if [[ "${GOPASS_WRITER:-0}" != 1 ]]; then
      echo "op-sa-sshkey: snapshot runs on the secauto writer host (qbert) only" >&2
      exit 2
    fi
    ssh_item "$1"
    entry="$GOPASS_PREFIX/$(slug "$ITEM_TITLE")"
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    if ! read_private_key "$work/key" || ! ssh-keygen -y -P "" -f "$work/key" >"$work/key.pub" 2>/dev/null; then
      echo "failed"
      exit 1
    fi
    # base64 of the exact bytes, like the gopass documents: a private key
    # needs its trailing newline, which gopass would otherwise not keep.
    if ! base64 -w0 "$work/key" | gopass insert -f "$entry/private-key-b64" >/dev/null 2>&1 ||
      ! gopass insert -f "$entry/public-key" <"$work/key.pub" >/dev/null 2>&1; then
      echo "failed (gopass insert)"
      exit 1
    fi
    gopass sync >/dev/null 2>&1 || echo "op-sa-sshkey: gopass sync failed; run gopass sync" >&2
    echo "snapshotted $entry $(fingerprint_of "$work/key.pub")"
    ;;

  place)
    from="op"
    replace=0
    while [[ "${1:-}" == --* ]]; do
      case "$1" in
        --replace) replace=1 ;;
        --from)
          shift
          from="${1:-}"
          ;;
        --from=*) from="${1#--from=}" ;;
        *) usage ;;
      esac
      shift
    done
    [[ "$from" == op || "$from" == gopass ]] || usage
    [[ "$#" -eq 2 ]] || usage
    item="$1"
    dest="$2"
    case "$dest" in
      /*) ;;
      *) dest="$PWD/$dest" ;;
    esac
    # Lexical check first, so nothing is created outside $HOME; the resolved
    # check below catches .. and symlinks.
    case "$dest" in
      "$HOME"/*) ;;
      *)
        echo "op-sa-sshkey: <dest> must be under \$HOME" >&2
        exit 2
        ;;
    esac
    dir="$(dirname "$dest")"
    mkdir -p "$dir"
    dir="$(cd "$dir" && pwd -P)"
    home="$(cd "$HOME" && pwd -P)"
    dest="$dir/$(basename "$dest")"
    case "$dest" in
      "$home"/*) ;;
      *)
        echo "op-sa-sshkey: <dest> must be under \$HOME" >&2
        exit 2
        ;;
    esac

    tmp="$(mktemp "$dir/.op-sa-sshkey.XXXXXX")"
    trap 'rm -f "$tmp" "$tmp.pub"' EXIT
    if [[ "$from" == op ]]; then
      ssh_item "$item"
      if ! read_private_key "$tmp"; then
        echo "failed"
        exit 1
      fi
    else
      entry="$GOPASS_PREFIX/$(slug "$item")/private-key-b64"
      if ! gopass show -o "$entry" 2>/dev/null | base64 -d >"$tmp" 2>/dev/null || [[ ! -s "$tmp" ]]; then
        echo "missing"
        exit 1
      fi
    fi
    if ! ssh-keygen -y -P "" -f "$tmp" >"$tmp.pub" 2>/dev/null; then
      echo "failed (not a usable private key)"
      exit 1
    fi
    fp="$(fingerprint_of "$tmp.pub")"

    if [[ -e "$dest" ]]; then
      cur="$(ssh-keygen -y -P "" -f "$dest" 2>/dev/null | ssh-keygen -l -E sha256 -f - 2>/dev/null | awk '{print $2}' || true)"
      if [[ -n "$cur" && "$cur" == "$fp" ]]; then
        echo "exists $dest $fp"
        exit 0
      fi
      if [[ "$replace" != 1 ]]; then
        echo "differs $dest (left alone; use --replace)"
        exit 1
      fi
    fi
    chmod 600 "$tmp"
    chmod 644 "$tmp.pub"
    mv -f "$tmp" "$dest"
    mv -f "$tmp.pub" "$dest.pub"
    trap - EXIT
    echo "placed $dest $fp"
    ;;

  *) usage ;;
esac
