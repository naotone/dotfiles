#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

mkdir -p "$TEST_DIR/default" "$TEST_DIR/local/.config/dotfiles"
touch "$TEST_DIR/local/.config/dotfiles/disable-1password-ssh-agent"

env -i DOTPATH="$ROOT_DIR" PATH=/usr/bin:/bin TERM=xterm-256color \
  /bin/zsh -f -s -- "$TEST_DIR" <<'ZSH'
set -e
brew() { print -r -- "$HOME/.homebrew"; }
direnv() { :; }

assert_socket() (
  local label="$1" expected="$3"
  export HOME="$2"
  source "$DOTPATH/zsh/init/10_env.zsh"
  if [[ "${SSH_AUTH_SOCK-}" != "$expected" ]]; then
    print -ru2 -- "FAIL: $label: expected '$expected', got '${SSH_AUTH_SOCK-}'"
    exit 1
  fi
)

default_home="$1/default"
local_home="$1/local"
export SSH_AUTH_SOCK="$1/inherited.sock"

assert_socket 'default mac' "$default_home" \
  "$default_home/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
assert_socket 'local opt-out' "$local_home" "$SSH_AUTH_SOCK"

SSH_CONNECTION=remote assert_socket 'SSH connection' "$default_home" "$SSH_AUTH_SOCK"
SSH_TTY=/dev/ttys001 assert_socket 'SSH tty' "$default_home" "$SSH_AUTH_SOCK"

unset SSH_AUTH_SOCK
assert_socket 'local opt-out without inherited socket' "$local_home" ''
print 'PASS: machine-local SSH agent selection'
ZSH
