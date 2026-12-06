#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

env -i PATH="$PATH" zsh -fc '
  set -euo pipefail

  source "$1/zsh/init/15_tmux_autostart.zsh"

  attach_status=0
  tmux() {
    print -r -- "$*"
    if [[ "$1" == attach ]]; then
      return "$attach_status"
    fi
  }

  assert_tmux_calls() {
    local label="$1" expected="$2" actual
    actual="$(dotfiles_maybe_autostart_tmux)"
    if [[ "$actual" != "$expected" ]]; then
      printf "FAIL: %s: expected %q, got %q\n" "$label" "$expected" "$actual"
      exit 1
    fi
  }

  assert_tmux_calls "TERM_PROGRAM unset" ""
  for terminal in Orca rex vscode cursor codex Apple_Terminal unknown ""; do
    TERM_PROGRAM="$terminal" assert_tmux_calls "TERM_PROGRAM=$terminal" ""
  done

  TERM_PROGRAM=ghostty assert_tmux_calls "Ghostty" "attach"
  TERM_PROGRAM=ghostty TMUX=existing assert_tmux_calls "Ghostty inside tmux" ""
  TERM_PROGRAM=ghostty SSH_CONNECTION="100.64.0.1 12345 100.64.0.2 22" \
    assert_tmux_calls "Ghostty over Tailscale SSH" ""

  attach_status=1
  TERM_PROGRAM=ghostty assert_tmux_calls "Ghostty without a session" "$(printf "attach\nnew-session")"

  print -r -- "PASS: tmux autostart conditions"
' tmux-autostart-test "$ROOT_DIR"
