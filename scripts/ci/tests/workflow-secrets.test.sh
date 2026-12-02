#!/usr/bin/env bash
# Offline check of how the workflows handle infrastructure identifiers (docs/conventions/repo-hygiene.md,
# "Infrastructure identifiers are secrets, not variables").
#
# GitHub prints every step's `env:` and `with:` values in the log header before any ::add-mask::
# runs, and never masks variables. So the workflows of this public repository must read the Azure
# ids, the resource group and the instance repo from SECRETS, and a reusable workflow only receives
# a secret the caller passes by name (otherwise it is an empty string, and the deploy skips green).
# The rules, checked on .github/workflows/*.yml:
#   1. No `vars.AZURE_*` and no `vars.INSTANCE_REPO` (any letter case, also `vars['AZURE_...']`).
#      The one exception is exactly the gate's line
#      `HAS_OLD_VARIABLES: ${{ vars.AZURE_CLIENT_ID != '' }}` (prints only true or false).
#   2. Every secret that _deploy-environment.yml reads is passed by name by every job of deploy.yml
#      that calls it (INSTANCE_REPO and INSTANCE_REPO_DEPLOY_KEY only by the jobs with
#      `instance-source: repo`), and no job uses `secrets: inherit`.
#   3. No `run:` body uses a `secrets` or `vars` expression, in any form (`${{ secrets.X }}`,
#      `${{ format(..., vars.X) }}`, `${{ a && secrets.X }}`): the step header prints the expanded
#      script before any mask. Pass the value through `env:` instead.
# The tests run the checks on the real workflows (they must pass) and on mutated copies (each
# mutation must be caught, with a message that names the problem).
#
# Usage: scripts/ci/tests/workflow-secrets.test.sh
# shellcheck disable=SC2016 # the ${{ }} expressions in single quotes are literal workflow text
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
WORKFLOWS="$ROOT/.github/workflows"
CALLEE="_deploy-environment.yml"
CALLER="deploy.yml"
OPTIONAL_SECRETS="INSTANCE_REPO INSTANCE_REPO_DEPLOY_KEY"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
OUT=""
STATUS=0
PASSED=0
FAILED=0

# ---------------------------------------------------------------------------------------------
# The checks. violations DIR prints one line per problem; it exits 1 when there is any.

# Rule 1.
check_vars() {
  local file
  for file in "$1"/*.yml; do
    awk -v f="${file##*/}" '
      /^[[:space:]]*#/ { next }
      tolower($0) ~ /vars(\.|\[.)(azure_|instance_repo)/ {
        if ($0 !~ /^[[:space:]]*HAS_OLD_VARIABLES: \$\{\{ vars\.AZURE_CLIENT_ID != \047\047 \}\}[[:space:]]*$/) {
          printf "%s:%d: an identifier read from a variable (use a secret): %s\n", f, NR, $0
        }
      }' "$file"
  done
}

# Rule 3.
check_run_bodies() {
  local file
  for file in "$1"/*.yml; do
    awk -v f="${file##*/}" '
      function flag(text) {
        if (tolower(text) ~ /\$\{\{.*(secrets|vars)(\.|\[)/) {
          printf "%s:%d: secrets or vars expression inside a run script (pass it through env): %s\n", f, NR, text
        }
      }
      {
        line = $0
        if (in_run) {
          if (line ~ /^[[:space:]]*$/) next
          rest = line
          sub(/^[[:space:]]*/, "", rest)
          if (length(line) - length(rest) > run_indent) { flag(line); next }
          in_run = 0
        }
        if (line ~ /^[[:space:]]*(- )?run:/) {
          rest = line
          sub(/^[[:space:]]*(- )?/, "", rest)
          run_indent = length(line) - length(rest)
          in_run = 1
          sub(/^run:[[:space:]]*/, "", rest)
          if (rest !~ /^[|>][-+0-9]*[[:space:]]*$/) flag(rest)
        }
      }' "$file"
  done
}

# Rule 2.
check_passed_secrets() {
  local dir=$1 needed
  needed=$(grep -vE '^[[:space:]]*#' "$dir/$CALLEE" | grep -oE 'secrets\.[A-Za-z0-9_]+' |
    sed 's/^secrets\.//' | grep -vx 'GITHUB_TOKEN' | sort -u | tr '\n' ' ')
  [ -n "$needed" ] || {
    echo "$CALLEE: reads no secret at all (the gate and the login need them)"
    return
  }
  awk -v callee="$CALLEE" -v caller="$CALLER" -v needed="$needed" -v optional="$OPTIONAL_SECRETS" '
    /^jobs:/ { injobs = 1; next }
    injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { job = $1; sub(/:$/, "", job); insec = 0; next }
    job == "" { next }
    /^    secrets:[[:space:]]*inherit/ { inherit[job] = 1; insec = 0; next }
    /^    secrets:[[:space:]]*$/ { insec = 1; next }
    insec && /^      [A-Za-z0-9_]+:/ {
      name = $1; sub(/:$/, "", name); passed[job SUBSEP name] = 1; next
    }
    insec && !/^[[:space:]]*(#.*)?$/ && !/^      / { insec = 0 }
    /^    uses:.*_deploy-environment\.yml/ { calls[job] = 1; ncalls++ }
    /^      instance-source:[[:space:]]*repo/ { repo[job] = 1 }
    END {
      n = split(needed, req, " ")
      split(optional, opt, " ")
      for (o in opt) isopt[opt[o]] = 1
      for (j in calls) {
        if (inherit[j]) printf "%s: job %s uses secrets: inherit (pass each secret by name)\n", caller, j
        for (i = 1; i <= n; i++) {
          s = req[i]
          if (isopt[s] && !repo[j]) continue
          if (!((j SUBSEP s) in passed)) {
            printf "%s: job %s does not pass the secret %s that %s reads (it would be empty in the called job)\n", caller, j, s, callee
          }
        }
      }
      if (ncalls == 0) printf "%s: no job calls %s\n", caller, callee
    }' "$dir/$CALLER"
}

violations() {
  local out
  out=$({
    check_vars "$1"
    check_passed_secrets "$1"
    check_run_bodies "$1"
  })
  [ -z "$out" ] || {
    printf '%s\n' "$out"
    return 1
  }
}

# ---------------------------------------------------------------------------------------------
# Test helpers

# fresh_copy: a copy of the real workflows in a new directory; prints its path.
fresh_copy() {
  local dir
  dir=$(mktemp -d "$WORK/wf.XXXXXX")
  cp "$WORKFLOWS"/*.yml "$dir/"
  printf '%s' "$dir"
}

# replace_in FILE FROM TO: replace the literal text FROM by TO (every occurrence).
replace_in() {
  FROM=$2 TO=$3 awk '{
    out = ""; line = $0
    while ((i = index(line, ENVIRON["FROM"])) > 0) {
      out = out substr(line, 1, i - 1) ENVIRON["TO"]
      line = substr(line, i + length(ENVIRON["FROM"]))
    }
    print out line
  }' "$1" >"$1.new"
  mv "$1.new" "$1"
}

# drop_nth FILE REGEX N: delete the Nth line that matches REGEX.
drop_nth() {
  awk -v re="$2" -v n="$3" '$0 ~ re { c++; if (c == n) next } { print }' "$1" >"$1.new"
  mv "$1.new" "$1"
}

# insert_after FILE REGEX TEXT: add the line TEXT after the first line that matches REGEX.
insert_after() {
  awk -v re="$2" -v text="$3" '{ print } !done && $0 ~ re { print text; done = 1 }' "$1" >"$1.new"
  mv "$1.new" "$1"
}

# run_check DIR: run all checks on DIR; sets OUT and STATUS.
run_check() {
  set +e
  OUT=$(violations "$1" 2>&1)
  STATUS=$?
  set -e
}

test_case() { printf '\n%s\n' "$1"; }

check() {
  local description=$1
  shift
  if "$@"; then
    PASSED=$((PASSED + 1))
    printf '  ok    %s\n' "$description"
  else
    FAILED=$((FAILED + 1))
    printf '  FAIL  %s\n' "$description"
    printf '%s\n' "$OUT" | sed 's/^/        | /'
  fi
}

passes() { [ "$STATUS" -eq 0 ] && [ -z "$OUT" ]; }
fails() { [ "$STATUS" -ne 0 ]; }
reports() { printf '%s' "$OUT" | grep -qF -- "$1"; }
does_not_report() { ! printf '%s' "$OUT" | grep -qF -- "$1"; }

# ---------------------------------------------------------------------------------------------
test_case "the real workflows"
run_check "$WORKFLOWS"
check "follow all three rules" passes
check "the callee reads the five identifiers as secrets" \
  [ "$(grep -vE '^[[:space:]]*#' "$WORKFLOWS/$CALLEE" | grep -oE 'secrets\.(AZURE_[A-Z_]+|INSTANCE_REPO)\b' | sort -u | wc -l | tr -d ' ')" -eq 5 ]
check "the callee job keeps its environment (without it the secrets are empty and the deploy skips green)" \
  grep -qF 'environment: ${{ inputs.environment }}' "$WORKFLOWS/$CALLEE"
check "deploy.yml has three jobs calling the callee" \
  [ "$(grep -c 'uses: ./.github/workflows/_deploy-environment.yml' "$WORKFLOWS/$CALLER")" -eq 3 ]

test_case "rule 1: an identifier read from a variable"
dir=$(fresh_copy)
replace_in "$dir/backup.yml" 'RESOURCE_GROUP: ${{ secrets.AZURE_RESOURCE_GROUP }}' 'RESOURCE_GROUP: ${{ vars.AZURE_RESOURCE_GROUP }}'
run_check "$dir"
check "is caught in backup.yml" fails
check "names the file and the rule" reports "backup.yml:"
check "the message says to use a secret" reports "use a secret"

dir=$(fresh_copy)
replace_in "$dir/$CALLEE" 'REPOSITORY: ${{ secrets.INSTANCE_REPO }}' 'REPOSITORY: ${{ vars.INSTANCE_REPO }}'
run_check "$dir"
check "vars.INSTANCE_REPO is caught" fails
check "names the callee" reports "$CALLEE:"

dir=$(fresh_copy)
replace_in "$dir/$CALLEE" 'client-id: ${{ secrets.AZURE_CLIENT_ID }}' 'client-id: ${{ vars.AZURE_CLIENT_ID }}'
run_check "$dir"
check "a variable in a with: of azure/login is caught" fails

dir=$(fresh_copy)
printf '%s\n' 'name: other' 'on: push' 'jobs:' '  a:' '    runs-on: ubuntu-latest' '    steps:' \
  '      - run: echo ok' '        env:' '          HAS_OLD_VARIABLES: ${{ vars.AZURE_TENANT_ID != '"''"' }}' >"$dir/other.yml"
run_check "$dir"
check "the gate exception covers only AZURE_CLIENT_ID" fails

dir=$(fresh_copy)
replace_in "$dir/$CALLEE" "HAS_OLD_VARIABLES: \${{ vars.AZURE_CLIENT_ID != '' }}" "HAS_OLD_VARIABLES: \${{ vars.AZURE_CLIENT_ID != 'x' && vars.AZURE_CLIENT_ID }}"
run_check "$dir"
check "the gate exception is exactly one line (a widened expression is caught)" fails

dir=$(fresh_copy)
replace_in "$dir/backup.yml" 'RESOURCE_GROUP: ${{ secrets.AZURE_RESOURCE_GROUP }}' "RESOURCE_GROUP: \${{ vars['AZURE_RESOURCE_GROUP'] }}"
run_check "$dir"
check "the bracket form vars['AZURE_...'] is caught" fails

dir=$(fresh_copy)
replace_in "$dir/backup.yml" 'RESOURCE_GROUP: ${{ secrets.AZURE_RESOURCE_GROUP }}' 'RESOURCE_GROUP: ${{ VARS.azure_resource_group }}'
run_check "$dir"
check "another letter case is caught" fails

test_case "rule 2: a secret the caller does not pass"
dir=$(fresh_copy)
drop_nth "$dir/$CALLER" '^      AZURE_TENANT_ID: ' 1
run_check "$dir"
check "is caught" fails
check "names the first job (e2e)" reports "job e2e does not pass the secret AZURE_TENANT_ID"
check "the other jobs are fine" does_not_report "job test does not pass"

dir=$(fresh_copy)
drop_nth "$dir/$CALLER" '^      AZURE_RESOURCE_GROUP: ' 3
run_check "$dir"
check "a secret missing in production is caught" fails
check "names the job production" reports "job production does not pass the secret AZURE_RESOURCE_GROUP"

dir=$(fresh_copy)
drop_nth "$dir/$CALLER" '^      INSTANCE_REPO: ' 1
run_check "$dir"
check "a missing INSTANCE_REPO in the test job is caught" fails
check "names the job test" reports "job test does not pass the secret INSTANCE_REPO"

dir=$(fresh_copy)
drop_nth "$dir/$CALLER" '^      INSTANCE_REPO_DEPLOY_KEY: ' 2
run_check "$dir"
check "a missing deploy key in the production job is caught" fails
check "names the job production" reports "job production does not pass the secret INSTANCE_REPO_DEPLOY_KEY"

dir=$(fresh_copy)
insert_after "$dir/$CALLEE" '^          RESOURCE_GROUP: ' '          EXTRA: ${{ secrets.NEW_THING }}'
run_check "$dir"
check "a new secret read by the callee but passed by nobody is caught" fails
check "in every job" [ "$(printf '%s\n' "$OUT" | grep -c 'secret NEW_THING')" -eq 3 ]

dir=$(fresh_copy)
awk '/^    secrets:[[:space:]]*$/ && !done { print "    secrets: inherit"; done = 1; next } { print }' "$dir/$CALLER" >"$dir/$CALLER.new"
mv "$dir/$CALLER.new" "$dir/$CALLER"
run_check "$dir"
check "secrets: inherit is refused" fails
check "says so" reports "uses secrets: inherit"

test_case "rule 3: secrets or vars inside a run script"
dir=$(fresh_copy)
insert_after "$dir/backup.yml" '-z "[$]RESOURCE_GROUP"' '          echo "${{ secrets.AZURE_TENANT_ID }}"'
run_check "$dir"
check "a secrets expression in a multi-line run is caught" fails
check "names the rule" reports "inside a run script"

dir=$(fresh_copy)
insert_after "$dir/backup.yml" '-z "[$]RESOURCE_GROUP"' '          echo "${{ format('"'"'{0}'"'"', secrets.AZURE_TENANT_ID) }}"'
run_check "$dir"
check "a secret inside format() in a run script is caught" fails

dir=$(fresh_copy)
insert_after "$dir/backup.yml" '-z "[$]RESOURCE_GROUP"' '          echo "${{ github.ref && secrets.AZURE_TENANT_ID }}"'
run_check "$dir"
check "a secret inside an && expression in a run script is caught" fails

dir=$(fresh_copy)
printf '%s\n' 'name: other' 'on: push' 'jobs:' '  a:' '    runs-on: ubuntu-latest' '    steps:' \
  '      - run: echo ${{ vars.FOO }}' >"$dir/other.yml"
run_check "$dir"
check "a vars expression in a one-line run is caught" fails
check "names the file" reports "other.yml:"

dir=$(fresh_copy)
printf '%s\n' 'name: other' 'on: push' 'jobs:' '  a:' '    runs-on: ubuntu-latest' '    steps:' \
  '      - name: ok' '        env:' '          VALUE: ${{ secrets.FOO }}' '        run: |' \
  '          echo "$VALUE" >/dev/null' '      - run: echo "${{ github.sha }}"' >"$dir/other.yml"
run_check "$dir"
check "a secret passed through env and other expressions in run are fine" passes

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
