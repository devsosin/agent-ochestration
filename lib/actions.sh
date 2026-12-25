# GitHub Actions settings: names the workflows read against names registered.
#
#? Project settings
#?   proj actions <name> [--repo <folder>]       Actions variable/secret names: read by workflows vs registered

# Compares the vars.*/secrets.* names the workflows read with the names registered on GitHub (repo, its
# Environments, org-level ones shared with the repo). Names only: values are never read (`gh secret list` cannot
# show them, and only the name field of variables is asked for).

actions_refs() { # actions_refs <checkout>: "vars NAME" / "secrets NAME" lines the workflows read, plus " optional"
  # when a workflow gives it a default (`vars.X || 'app'`) or tests whether it is set (`vars.X != ''`). Comments skipped.
  local text all opt n
  text="$({ cat "$1"/.github/workflows/*.yml "$1"/.github/workflows/*.yaml 2>/dev/null || true; } | sed -E 's/(^|[[:space:]])#.*//')"
  opt="$(printf '%s\n' "$text" | grep -oE "(vars|secrets)\.[A-Za-z_][A-Za-z0-9_]*[[:space:]]*(\|\||[!=]=[[:space:]]*'')" \
    | grep -oE '^(vars|secrets)\.[A-Za-z0-9_]+' | sort -u || true)"
  all="$(printf '%s\n' "$text" | grep -oE '(vars|secrets)\.[A-Za-z_][A-Za-z0-9_]*' | { grep -vx 'secrets.GITHUB_TOKEN' || true; } | sort -u)"
  for n in $all; do
    if printf '%s\n' "$opt" | grep -qx "$n"; then echo "${n%%.*} ${n#*.} optional"; else echo "${n%%.*} ${n#*.}"; fi
  done
}

actions_names() { # actions_names <owner/repo>: "<vars|secrets> NAME <where>" for every registered name
  local r="$1" e
  ghl() { local o; o="$(gh "$@" 2>/dev/null)" || return 0; [ -z "$o" ] || printf '%s\n' "$o"; }   # an API error body comes on stdout
  ghl variable list -R "$r" --json name -q '.[].name' | sed 's/^/vars /; s/$/ repo/'
  ghl secret list -R "$r" --json name -q '.[].name' | sed 's/^/secrets /; s/$/ repo/'
  ghl api "repos/$r/actions/organization-variables" -q '.variables[].name' | sed 's/^/vars /; s/$/ org/'
  ghl api "repos/$r/actions/organization-secrets" -q '.secrets[].name' | sed 's/^/secrets /; s/$/ org/'
  for e in $(ghl api "repos/$r/environments" -q '.environments[].name'); do
    ghl variable list -R "$r" -e "$e" --json name -q '.[].name' | sed "s/^/vars /; s/\$/ env:$e/"
    ghl secret list -R "$r" -e "$e" --json name -q '.[].name' | sed "s/^/secrets /; s/\$/ env:$e/"
  done
  return 0
}

cmd_actions() { # proj actions <name> [--repo <folder>]
  local name="${1:-}" dir r refs have kind n where other bad=0
  require_project "$name"; shift
  dir="$(project_var "$name" PROJECT_DIR)"
  if [ "${1:-}" = --repo ]; then dir="$dir/${2:-}"; fi
  is_repo "$dir" || die "$(tilde "$dir") is not a git repository (workspace: --repo <folder>)"
  r="$(git -C "$dir" remote get-url origin 2>/dev/null | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')"
  [ -n "$r" ] || die "$(tilde "$dir") has no GitHub remote"
  refs="$(actions_refs "$dir")"
  [ -n "$refs" ] || { echo "no vars.* or secrets.* in $(tilde "$dir")/.github/workflows"; return 0; }
  have="$(actions_names "$r")"
  echo "$r: names the workflows read (values are not read)"
  while read -r kind n opt; do
    where="$(printf '%s\n' "$have" | awk -v k="$kind" -v n="$n" '$1 == k && $2 == n {print $3}' | tr '\n' ' ')"
    if [ -n "$where" ]; then printf 'ok       %-8s %-28s %s\n' "$kind" "$n" "$where"; continue; fi
    other="$(printf '%s\n' "$have" | awk -v k="$kind" -v n="$n" '$1 != k && $2 == n {print $3}' | tr '\n' ' ')"
    if [ -n "$other" ]; then
      printf 'WRONG    %-8s %-28s registered as %s in %s(re-register it as %s)\n' "$kind" "$n" \
        "$([ "$kind" = vars ] && echo secret || echo variable)" "$other" "$([ "$kind" = vars ] && echo variable || echo secret)"
      bad=1
    elif [ -n "$opt" ]; then
      printf 'default  %-8s %-28s not set; the workflow has a default or treats it as optional\n' "$kind" "$n"
    else
      printf 'MISSING  %-8s %s\n' "$kind" "$n"; bad=1
    fi
  done <<EOF2
$refs
EOF2
  return "$bad"
}
