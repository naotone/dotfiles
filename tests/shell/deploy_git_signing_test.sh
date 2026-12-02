#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd -P)"
TMP_HOME="$(mktemp -d /tmp/dotfiles_deploy_git_signing.XXXXXX)"
trap 'rm -rf "$TMP_HOME"' EXIT

export HOME="$TMP_HOME"
export XDG_CONFIG_HOME="$HOME/.config"
unset GIT_CONFIG GIT_CONFIG_GLOBAL GIT_CONFIG_PARAMETERS
export GIT_CONFIG_COUNT=0

key="$HOME/.ssh/id_ed25519_github_m1"
config_dir="$HOME/.config/git"
config="$config_dir/local.conf"
source_config="$ROOT_DIR/etc/git/local.conf"
fallback_signer='/Applications/1Password.app/Contents/MacOS/op-ssh-sign'
fallback_key="$(git config --file "$ROOT_DIR/.gitconfig" --get user.signingkey)"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

deploy() {
  make --no-print-directory -C "$ROOT_DIR" deploy >/dev/null
}

assert_setting() {
  local actual
  actual="$(git config --global --includes --get "$1")"
  [[ "$actual" == "$2" ]] || fail "expected $1 to be '$2', got '$actual'"
}

mkdir -p "$HOME/.ssh" "$HOME/.tmux/plugins/tpm"
touch "$key.pub"
deploy
[[ ! -e "$config" && ! -L "$config" ]] || fail 'a public key alone enabled M1 signing'
assert_setting gpg.ssh.program "$fallback_signer"
assert_setting user.signingkey "$fallback_key"

mkdir -p "$config_dir"
printf '[core]\n  editor = legacy-editor\n' > "$config"
touch "$config_dir/allowed_signers"
deploy
[[ -f "$config" && ! -L "$config" ]] || fail 'deploy changed a manual config without the key'
assert_setting core.editor legacy-editor

touch "$key"
deploy
[[ -L "$config" && "$(readlink "$config")" == "$source_config" ]] ||
  fail 'deploy did not link the M1 signing config'
assert_setting gpg.ssh.program /usr/bin/ssh-keygen
assert_setting user.signingkey '~/.ssh/id_ed25519_github_m1'

deploy
backups=("$config".backup.*)
[[ "${#backups[@]}" -eq 1 && -f "${backups[0]}" ]] || fail 'expected one backup of the manual config'
[[ "$(git config --file "${backups[0]}" --get core.editor)" == legacy-editor ]] ||
  fail 'deploy did not preserve the previous config in the backup'

rm "$key"
deploy
[[ ! -e "$config" && ! -L "$config" ]] || fail 'deploy did not unlink the config after key removal'
assert_setting gpg.ssh.program "$fallback_signer"
assert_setting user.signingkey "$fallback_key"

touch "$key"
deploy
printf 'n\n' | make --no-print-directory -C "$ROOT_DIR" clean >/dev/null
[[ ! -e "$config" && ! -L "$config" ]] || fail 'clean did not unlink the M1 signing config'
[[ -f "$config_dir/allowed_signers" ]] || fail 'allowed_signers was lost'

echo 'PASS: deploy selects Git signing by key presence and manages only its config link'
