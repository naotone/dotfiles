#!/bin/bash
set -euo pipefail

root_dir="$(cd "$(dirname "$0")/../.." && pwd)"
node --test "$root_dir/tests/shell/fixtures/raycast_youtube_transcript_test.cjs"
