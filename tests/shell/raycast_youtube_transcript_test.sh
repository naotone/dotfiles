#!/bin/bash
set -euo pipefail

root_dir="$(cd "$(dirname "$0")/../.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
command_path="$root_dir/raycast/copy-youtube-transcript.sh"

cat > "$test_dir/osascript" <<'EOF'
#!/bin/bash
set -euo pipefail
test "$1" = -
[[ "$2" == *'function startTranscriptCopy(token)'* ]]
test -n "$3"
cat > "$MOCK_APPLESCRIPT"
printf '%s\n' "$MOCK_SAFARI_RESULT"
exit "${MOCK_SAFARI_EXIT:-0}"
EOF
cat > "$test_dir/pbcopy" <<'EOF'
#!/bin/bash
cat > "$MOCK_CLIPBOARD"
EOF
chmod +x "$test_dir/osascript" "$test_dir/pbcopy"

export PATH="$test_dir:$PATH"
export MOCK_APPLESCRIPT="$test_dir/command.applescript"
export MOCK_CLIPBOARD="$test_dir/clipboard"
transcript=$'行その1 🌊\nThe second line\n行その1 🌊'
status="$(MOCK_SAFARI_RESULT=$'ok\n'"$transcript" bash "$command_path")"
test -n "$status"
test "$(cat "$MOCK_CLIPBOARD")" = "$transcript"
rg -q 'do JavaScript' "$MOCK_APPLESCRIPT"
if rg -q 'is not running|count of windows' "$MOCK_APPLESCRIPT"; then
    echo 'Safari preflight can reject an open video before reading the active document' >&2
    exit 1
fi
rg -q 'tell application id safariBundleID' "$MOCK_APPLESCRIPT"
rg -q 'set activeDocument to front document' "$MOCK_APPLESCRIPT"

printf 'keep this' > "$MOCK_CLIPBOARD"
MOCK_SAFARI_RESULT=$'ok\n'"$transcript" bash "$command_path" --stdout > "$test_dir/stdout" 2> "$test_dir/stderr"
printf '%s' "$transcript" > "$test_dir/expected"
cmp "$test_dir/expected" "$test_dir/stdout"
test ! -s "$test_dir/stderr"
test "$(cat "$MOCK_CLIPBOARD")" = 'keep this'

for failure in no-tab unsupported unavailable page-changed timeout incomplete filtered busy automation-denied javascript-denied unexpected ok; do
    printf 'keep this' > "$MOCK_CLIPBOARD"
    if status="$(MOCK_SAFARI_RESULT="$failure" bash "$command_path" 2>&1)"; then
        echo "Expected failure for $failure" >&2
        exit 1
    fi
    test -n "$status"
    test "$(cat "$MOCK_CLIPBOARD")" = 'keep this'
    if MOCK_SAFARI_RESULT="$failure" bash "$command_path" --stdout > "$test_dir/stdout" 2> "$test_dir/stderr"; then
        echo "Expected --stdout failure for $failure" >&2
        exit 1
    fi
    test ! -s "$test_dir/stdout"
    test "$(cat "$test_dir/stderr")" = "$status"
    test "$(cat "$MOCK_CLIPBOARD")" = 'keep this'
done

if MOCK_SAFARI_EXIT=1 MOCK_SAFARI_RESULT=$'ok\nincorrect data' bash "$command_path" > /dev/null 2>&1; then
    echo 'Expected Safari command failure' >&2
    exit 1
fi
test "$(cat "$MOCK_CLIPBOARD")" = 'keep this'
echo 'PASS: Raycast clipboard and failure handling'
