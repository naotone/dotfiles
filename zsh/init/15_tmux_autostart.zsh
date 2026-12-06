dotfiles_is_tailscale_ssh_session() {
  local remote_ip

  if [[ -z "${SSH_CONNECTION-}" ]]; then
    return 1
  fi

  remote_ip="${SSH_CONNECTION%% *}"
  [[ "$remote_ip" == 100.* ]]
}

dotfiles_maybe_autostart_tmux() {
  if [[ "${TERM_PROGRAM-}" != "ghostty" || -n "${TMUX-}" ]]; then
    return 0
  fi

  if dotfiles_is_tailscale_ssh_session; then
    return 0
  fi

  tmux attach || tmux new-session
}
