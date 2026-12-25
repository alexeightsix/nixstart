#!/bin/sh
# A stand-in for gh in tests/gather_test.lua: logs each call to
# $FAKE_DIR/gh.argv (one line per call) and prints canned JSON.
d=${FAKE_DIR:?}
echo "$*" >>"$d/gh.argv"
if [ "$1 $2" = "auth status" ]; then
  [ "${FAKE_GH_AUTH:-ok}" = ok ] && exit 0
  echo "You are not logged into any GitHub hosts." >&2; exit 1
fi
case "$1 $2" in
  "pr view")
    echo '{"number":12,"title":"Fix seven","url":"https://github.com/acme/shop/pull/12","state":"OPEN","author":{"login":"samr"},"body":"Fixes ACME-7","headRefName":"sam/acme-7","baseRefName":"main","reviewDecision":"APPROVED","statusCheckRollup":[{"name":"build","conclusion":"SUCCESS","detailsUrl":"u"}],"commits":[{"oid":"abcdef1234","messageHeadline":"Fix","committedDate":"2026-12-01T00:00:00Z","authors":[{"login":"samr"}]}],"files":[{"path":"a.go","additions":1,"deletions":2}],"reviews":[],"comments":[],"additions":1,"deletions":2,"labels":[]}' ;;
  "pr list")
    case "$*" in
      *--head*) echo '[{"number":12}]' ;;
      *) echo '[{"number":12,"title":"Fix seven","state":"OPEN","author":{"login":"samr"},"updatedAt":"2026-12-01T00:00:00Z","url":"u","isDraft":false}]' ;;
    esac ;;
  "search prs") echo '[{"number":12}]' ;;
  "search commits") echo '[{"sha":"abcdef1234","commit":{"message":"ACME-7: fix\n\nbody","author":{"name":"Sam","date":"2026-12-01T00:00:00Z"}},"url":"u"}]' ;;
  api*)
    case "$2" in
      */comments*) echo '[{"user":{"login":"jlee"},"path":"a.go","line":3,"body":"why?","created_at":"2026-12-01T00:00:00Z","html_url":"u"}]' ;;
      */commits*) echo '[{"sha":"1234567890","commit":{"message":"Recent work","author":{"name":"Sam","date":"2026-12-02T00:00:00Z"}},"author":{"login":"samr"},"html_url":"u"}]' ;;
      *) echo '[]' ;;
    esac ;;
  *) echo "fake gh: unexpected $*" >&2; exit 1 ;;
esac
