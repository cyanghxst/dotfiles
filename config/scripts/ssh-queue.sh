#!/usr/bin/env bash

# ssh to a host, taking turns with other ssh-queue calls for the 1Password
# approval. rex-reset opens several ssh panes at once; 1Password shows one
# prompt and parks the rest in the menu bar, where they time out after a
# minute and the agent answers "agent refused operation".
#
# Under the lock, `ssh host true` opens the ControlMaster connection, which
# ControlPersist keeps alive in the background. The real session then reuses
# it without asking again. If that step fails, the real ssh still runs, so
# the pane shows the error and the command is one up-arrow away.
#
# ConnectTimeout keeps an unreachable host from holding the lock for the
# ~75s TCP timeout, which would push the panes behind it past lockf's wait.
#
# Away from home the 192.168.1.x hosts are only reachable over Tailscale,
# through the subnet router at home. If the host's ssh port doesn't answer,
# turn Tailscale on and wait for the route before taking the lock. This uses
# the app's own CLI: the Homebrew `tailscale` talks to a tailscaled daemon
# that isn't running and reports "stopped" even when the app is up.
#
# usage: ssh-queue HOST [ssh args...]

host="${1:?usage: ssh-queue HOST [ssh args...]}"
lock="$HOME/.ssh/cm/.approval.lock"
mkdir -p "${lock%/*}"

ts=/Applications/Tailscale.app/Contents/MacOS/Tailscale
read -r addr port < <(ssh -G "$host" 2>/dev/null |
  awk '$1 == "hostname" { h = $2 } $1 == "port" { p = $2 } END { print h, p }')
reachable() { nc -z -G 2 "$addr" "$port" >/dev/null 2>&1; }

if [[ -x $ts ]] && ! reachable; then
  pgrep -qf "$ts" || { open -ga Tailscale; sleep 2; }
  if ! "$ts" status >/dev/null 2>&1; then
    echo "ssh-queue: $host unreachable, starting Tailscale" >&2
    "$ts" up >/dev/null 2>&1
  fi
  for _ in {1..15}; do reachable && break; sleep 1; done
fi

lockf -t 300 "$lock" ssh -n -o ConnectTimeout=10 "$host" true
exec ssh "$@"
