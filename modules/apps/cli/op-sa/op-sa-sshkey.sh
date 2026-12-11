# op-sa-sshkey: place SSH keys from the 1Password `automation` vault, with no
# model in the loop. Usable by anyone, Claude Code included.
#
# The private key goes from `op read` straight into a 0600 temp file beside the
# destination and is moved into place; it never passes through a variable,
# stdout or stderr. The only output is a status word, a path, and the public
# fingerprint (public information). Only SSH Key items in the automation vault
# are accepted; every other vault and category is refused.
#
# $OP_SA is set by the Nix wrapper to the op-sa binary.
set -euo pipefail

VAULT="automation"

usage() {
  cat >&2 <<'EOF'
usage:
  op-sa-sshkey list                         SSH Key items in the automation vault: title, fingerprint
  op-sa-sshkey place <item> <dest>          write the key to <dest> (0600) and <dest>.pub
                                            placed | exists (same key) | differs (left alone)
  op-sa-sshkey place --replace <item> <dest>  overwrite <dest> when it holds a different key
<dest> must be under $HOME. <item> is the item title or ID.
EOF
  exit 2
}

op_sa() {
  env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT "$OP_SA" "$@" 2>/dev/null
}

fingerprint_of() { # public key file -> SHA256 fingerprint
  ssh-keygen -l -E sha256 -f "$1" 2>/dev/null | awk '{print $2}'
}

cmd="${1:-}"
[[ -n "$cmd" ]] || usage
shift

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

  place)
    replace=0
    if [[ "${1:-}" == --replace ]]; then
      replace=1
      shift
    fi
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

    if ! meta="$(op_sa item get "$item" --vault "$VAULT" --format json)"; then
      echo "missing"
      exit 1
    fi
    category="$(jq -r '.category' <<<"$meta")"
    id="$(jq -r '.id' <<<"$meta")"
    if [[ "$category" != SSH_KEY ]]; then
      echo "op-sa-sshkey: $item is not an SSH Key item ($category)" >&2
      exit 1
    fi

    umask 077
    tmp="$(mktemp "$dir/.op-sa-sshkey.XXXXXX")"
    trap 'rm -f "$tmp" "$tmp.pub"' EXIT
    if ! op_sa read "op://$VAULT/$id/private key?ssh-format=openssh" >"$tmp" || [[ ! -s "$tmp" ]]; then
      echo "failed"
      exit 1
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
