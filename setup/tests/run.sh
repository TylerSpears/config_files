#!/usr/bin/env bash
# Run the setup tests.
#
#   bash setup/tests/run.sh [FILE...]
#
# Runs every test_* function in FILE (default: setup/tests/test_*.sh), each in a
# subshell after t_setup. test_sandbox* files run only with SANDBOX_TESTS=1.
set -u -o pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=setup/tests/lib.sh
. "$here/lib.sh"

files=("$@")
[ ${#files[@]} -gt 0 ] || files=("$here"/test_*.sh)

passed=0
failed=0
for f in "${files[@]}"; do
  base=${f##*/}
  case $base in
    test_sandbox*) [ "${SANDBOX_TESTS:-0}" = 1 ] || continue ;;
  esac
  tests=$(sed -nE 's/^(test_[A-Za-z0-9_]+)[[:space:]]*\(\).*/\1/p' "$f")
  for t in $tests; do
    log=$(
      (
        # shellcheck source=/dev/null
        . "$f"
        t_setup || exit 1
        trap t_teardown EXIT
        "$t"
        if [ "$T_FAILED" != 0 ] && [ -n "$OUT" ]; then
          printf '  --- last install.sh output (exit %s) ---\n' "$STATUS"
          printf '%s\n' "$OUT" | sed 's/^/  | /'
        fi
        exit "$T_FAILED"
      ) 2>&1
    )
    if [ $? = 0 ]; then
      passed=$((passed + 1))
      printf 'ok %s::%s\n' "$base" "$t"
    else
      failed=$((failed + 1))
      printf 'not ok %s::%s\n' "$base" "$t"
      [ -n "$log" ] && printf '%s\n' "$log"
    fi
  done
done

printf '%d passed, %d failed\n' "$passed" "$failed"
[ "$failed" = 0 ]
