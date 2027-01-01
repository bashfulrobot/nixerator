# op-sa-check: value-free questions about 1Password items, answered by a fixed
# script (no model), usable by anyone including Claude Code.
#
# Every answer is a fixed word, a label, a date or a name. No value, length,
# prefix or hash is ever printed: values are read only inside jq or a shell
# variable and reduced to set/empty or same/differs before anything is output.
# op's own stderr is always dropped. Only vaults the service account can read
# are visible: "missing" can also mean "no access" (see `vaults`).
#
# $OP_SA is set by the Nix wrapper to the op-sa binary.
# shellcheck disable=SC2154
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage:
  op-sa-check has <op://vault/item[/section]/field>   set | empty | missing
  op-sa-check fields <op://vault/item>                 label, type, set|empty per field
  op-sa-check paths <op://vault/item>                  op:// ref, type, set|empty per field (refs only, no values)
  op-sa-check refs <file>                              each op:// ref in the file: set | empty | missing
  op-sa-check same <op://...field> <gopass-entry>      same | differs | missing (single-line values)
  op-sa-check meta <op://vault/item>                   created, updated, expires (if any)
  op-sa-check vaults                                   vault names the service account can see
EOF
  exit 2
}

# op as the service account. The caller may be Claude Code; this script prints
# no value, so the CLAUDECODE refusal in op-sa does not apply here.
op_sa() {
  env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u PI_CODING_AGENT "$OP_SA" "$@" 2>/dev/null
}

# Split an op:// reference into REF_VAULT, REF_ITEM, REF_SECTION, REF_FIELD.
# A ?query suffix (e.g. ?attribute=otp) is ignored.
parse_ref() {
  local ref="${1%%\?*}" rest
  [[ "$ref" == op://* ]] || return 1
  rest="${ref#op://}"
  IFS='/' read -r -a parts <<<"$rest"
  REF_VAULT="${parts[0]:-}"
  REF_ITEM="${parts[1]:-}"
  REF_SECTION=""
  REF_FIELD=""
  case "${#parts[@]}" in
    2) ;;
    3) REF_FIELD="${parts[2]}" ;;
    4)
      REF_SECTION="${parts[2]}"
      REF_FIELD="${parts[3]}"
      ;;
    *) return 1 ;;
  esac
  [[ -n "$REF_VAULT" && -n "$REF_ITEM" ]]
}

item_json() {
  op_sa item get "$REF_ITEM" --vault "$REF_VAULT" --format json
}

# set | empty | missing for one field reference.
field_state() {
  local json
  parse_ref "$1" && [[ -n "$REF_FIELD" ]] || {
    echo invalid
    return
  }
  if ! json="$(item_json)"; then
    echo missing
    return
  fi
  jq -r --arg f "$REF_FIELD" --arg s "$REF_SECTION" '
    [ (.fields // [])[]
      | select(.label == $f or .id == $f)
      | select($s == "" or .section.label == $s or .section.id == $s) ]
    | if length == 0 then "missing"
      elif ((.[0].value // "") | tostring) == "" then "empty"
      else "set" end
  ' <<<"$json"
}

cmd="${1:-}"
[[ -n "$cmd" ]] || usage
shift

case "$cmd" in
  has)
    [[ "$#" -eq 1 ]] || usage
    state="$(field_state "$1")"
    echo "$state"
    [[ "$state" == set ]]
    ;;

  fields)
    [[ "$#" -eq 1 ]] || usage
    parse_ref "$1" || usage
    if ! json="$(item_json)"; then
      echo missing
      exit 1
    fi
    jq -r '
      (.fields // [])[]
      | [ ((.section.label // "") | if . == "" then "-" else . end),
          (.label // .id),
          (.type // "-"),
          (if ((.value // "") | tostring) == "" then "empty" else "set" end) ]
      | @tsv
    ' <<<"$json"
    ;;

  paths)
    [[ "$#" -eq 1 ]] || usage
    parse_ref "$1" || usage
    if ! json="$(item_json)"; then
      echo missing
      exit 1
    fi
    # Reference paths are names, not secrets: vault, item title, section, label.
    jq -r '
      .vault.name as $v | .title as $t
      | (.fields // [])[]
      | select((.label // .id) != "")
      | [ "op://\($v)/\($t)/" + (if ((.section.label // "") != "") then "\(.section.label)/" else "" end) + (.label // .id),
          (.type // "-"),
          (if ((.value // "") | tostring) == "" then "empty" else "set" end) ]
      | @tsv
    ' <<<"$json"
    ;;

  refs)
    [[ "$#" -eq 1 && -r "$1" ]] || usage
    bad=0
    # Only the op:// references themselves are taken from the file; nothing
    # else in it is printed.
    while IFS= read -r ref; do
      state="$(field_state "$ref")"
      printf '%s\t%s\n' "$ref" "$state"
      [[ "$state" == set ]] || bad=1
    # A reference ends at a quote, backtick, bracket, comma, semicolon, # or
    # line end; item names may contain spaces, so trailing spaces are trimmed.
    done < <(grep -oE 'op://[^"'"'"'`}),;#]+' "$1" | sed -E 's/[[:space:]]+$//' | sort -u)
    exit "$bad"
    ;;

  same)
    [[ "$#" -eq 2 ]] || usage
    state="$(field_state "$1")"
    if [[ "$state" != set ]]; then
      echo "$state"
      exit 1
    fi
    parse_ref "$1"
    json="$(item_json)"
    a="$(jq -r --arg f "$REF_FIELD" --arg s "$REF_SECTION" '
      [ (.fields // [])[]
        | select(.label == $f or .id == $f)
        | select($s == "" or .section.label == $s or .section.id == $s) ]
      | if length == 0 then "" else ((.[0].value // "") | tostring) end
    ' <<<"$json" | sha256sum)"
    if ! b="$(gopass show -o "$2" 2>/dev/null)"; then
      echo missing
      exit 1
    fi
    b="$(printf '%s\n' "$b" | sha256sum)"
    if [[ "$a" == "$b" ]]; then
      echo same
    else
      echo differs
      exit 1
    fi
    ;;

  meta)
    [[ "$#" -eq 1 ]] || usage
    parse_ref "$1" || usage
    if ! json="$(item_json)"; then
      echo missing
      exit 1
    fi
    jq -r '
      "created\t\(.created_at // "-")",
      "updated\t\(.updated_at // "-")",
      ( (.fields // [])[]
        | select(.type == "DATE" and ((.label // .id) | ascii_downcase | test("expir")))
        | "expires\t\(.value // "-" | if type == "number" then todate else . end)" )
    ' <<<"$json"
    ;;

  vaults)
    [[ "$#" -eq 0 ]] || usage
    if ! json="$(op_sa vault list --format json)"; then
      echo "op-sa-check: vault list failed" >&2
      exit 1
    fi
    jq -r '.[].name' <<<"$json" | sort
    ;;

  *) usage ;;
esac
