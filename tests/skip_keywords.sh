#!/usr/bin/env bash
# Checks which skip keywords a review run's prompt is told to stop at
# (skip_keywords_for in lib.sh). A run starts on a title that has a keyword only
# because my review was requested or the owner asked; it must be able to post.

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$TESTS/../scripts/lib.sh"
SKIP_TITLE_KEYWORDS=("S.Y.S.T.E.M" "do not review")
ALL='["S.Y.S.T.E.M","do not review"]'

failed=0
check() {
  if [ "$2" = "$3" ]; then
    echo "ok   $1"
  else
    failed=1
    echo "FAIL $1: expected $2, got $3"
  fi
}

check "a title without a keyword stops at all of them" "$ALL" "$(skip_keywords_for 'HUB-1 a fix')"
check "a title that already has a keyword does not stop at it" '["do not review"]' "$(skip_keywords_for 'S.Y.S.T.E.M sweep 2')"
check "the case is ignored" '["S.Y.S.T.E.M"]' "$(skip_keywords_for 'WIP: Do Not Review yet')"
check "the dots are plain text" "$ALL" "$(skip_keywords_for 'SxYxSxTxExM sweep')"
check "a title with every keyword stops at none" '[]' "$(skip_keywords_for 's.y.s.t.e.m, do not review')"
check "shell pattern characters in a title are plain text" "$ALL" "$(skip_keywords_for '[*] $(x) ? fix')"
SKIP_TITLE_KEYWORDS=("a*b")
check "shell pattern characters in a keyword are plain text" '["a*b"]' "$(skip_keywords_for 'axxb')"
SKIP_TITLE_KEYWORDS=()
check "no keywords, nothing to stop at" '[]' "$(skip_keywords_for 'S.Y.S.T.E.M sweep 2')"
SKIP_TITLE_KEYWORDS=('a"b')
skip_keywords_for 'x' >/dev/null 2>&1
check "a keyword that could end a jq string is refused" 1 "$?"

exit "$failed"
