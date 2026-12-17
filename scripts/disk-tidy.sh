#!/usr/bin/env bash
# disk-tidy.sh — prune global dev caches when the Data volume runs low.
#
# Run weekly by launchd. `make disk-tidy-install` copies this script to
# ~/.local/bin, so the job keeps working if the repo clone is deleted.
# Does nothing while free space is above DISK_TIDY_MIN_FREE_GB (default 50).
# Steps remove caches and unused tool versions, which can be downloaded again.
# Packages installed globally inside a pruned node or ruby version go with it.
#
# Never touched: Docker containers and volumes, ~/.terraform.d/plugin-cache,
# *.tfstate, mise Python installs (venvs and pipx tools are built on them).
#
# Usage: disk-tidy.sh [--force] [--dry-run]
#   --force    run even when free space is above the threshold
#   --dry-run  print the steps, change nothing
#
# Log: ~/Library/Logs/disk-tidy.log (a summary line per step with GiB freed,
# plus each tool's own output).

set -uo pipefail

# launchd starts jobs with a minimal PATH.
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

MIN_FREE_GB="${DISK_TIDY_MIN_FREE_GB:-50}"
LOG="${DISK_TIDY_LOG:-$HOME/Library/Logs/disk-tidy.log}"
VOLUME="/System/Volumes/Data"
CLAUDE_MEM_WORKER="$HOME/.claude/plugins/marketplaces/thedotmack/plugin/scripts/worker-service.cjs"
DRY_RUN=0
FAILED=()
TOTAL_FREED_KB=0

free_kb() { df -k "$VOLUME" | awk 'NR==2 {print $4}'; }

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"; }

# Reads `mise prune --dry-run` output on stdin; prints each prunable tool once,
# without its version, leaving python out.
prunable_tools() {
  grep -o '^mise [^ ]* is prunable' | awk '{print $2}' | sed 's/@[^@]*$//' | sort -u | grep -vx python
}

# run_step <name> <command...>: runs one step, logs the space it freed.
run_step() {
  local name="$1"; shift
  if [ "$DRY_RUN" -eq 1 ]; then log "dry-run  $name: $*"; return 0; fi
  local before after rc
  before=$(free_kb)
  "$@" >>"$LOG" 2>&1
  rc=$?
  after=$(free_kb)
  TOTAL_FREED_KB=$(( TOTAL_FREED_KB + after - before ))
  if [ "$rc" -eq 0 ]; then
    log "ok       $name: freed $(( (after - before) / 1048576 )) GiB"
  else
    log "FAILED   $name (exit $rc)"
    FAILED+=("$name")
  fi
}

# with_timeout <seconds> <command...>: older macOS has no `timeout`; run without a limit there.
with_timeout() {
  if command -v timeout >/dev/null; then timeout "$@"; else shift; "$@"; fi
}

# claude-mem's chroma-mcp runs from the uv cache and holds its lock, so
# `uv cache prune` would block on it. Stop the worker, prune, start it again.
uv_prune() {
  local restart=0 rc
  if [ -f "$CLAUDE_MEM_WORKER" ] && command -v bun >/dev/null &&
     pgrep -f "worker-service.cjs --daemon" >/dev/null; then
    bun "$CLAUDE_MEM_WORKER" stop && restart=1
  fi
  # Give up after 60 s if another uv process holds the lock, so claude-mem is not down long.
  with_timeout 1800 env UV_LOCK_TIMEOUT=60 uv cache prune
  rc=$?
  [ "$restart" -eq 1 ] && bun "$CLAUDE_MEM_WORKER" start >/dev/null
  return "$rc"
}

mise_prune() {
  local tools
  tools=$(mise prune --dry-run 2>&1 | prunable_tools) || true
  [ -n "$tools" ] || return 0
  # shellcheck disable=SC2086  # one argument per tool name
  mise prune --yes $tools
}

docker_prune() {
  with_timeout 10 docker info >/dev/null 2>&1 || { echo "docker not running, skipped"; return 0; }
  docker builder prune -f --filter until=720h
}

notify() {
  osascript -e "display notification \"$1\" with title \"disk-tidy\"" >/dev/null 2>&1 || true
}

main() {
  local force=0 arg
  for arg in "$@"; do
    case "$arg" in
      --force) force=1 ;;
      --dry-run) DRY_RUN=1 ;;
      *) echo "usage: $0 [--force] [--dry-run]" >&2; return 2 ;;
    esac
  done
  case "$MIN_FREE_GB" in
    ''|*[!0-9]*) echo "DISK_TIDY_MIN_FREE_GB must be a whole number of GiB, got '$MIN_FREE_GB'" >&2; return 2 ;;
  esac
  mkdir -p "$(dirname "$LOG")"

  local free_gb=$(( $(free_kb) / 1048576 ))
  if [ "$force" -eq 0 ] && [ "$free_gb" -ge "$MIN_FREE_GB" ]; then
    log "skip     ${free_gb} GiB free, threshold ${MIN_FREE_GB} GiB"
    return 0
  fi
  log "start    ${free_gb} GiB free, threshold ${MIN_FREE_GB} GiB"

  command -v uv >/dev/null && run_step "uv cache prune" uv_prune
  command -v pnpm >/dev/null && run_step "pnpm store prune" pnpm store prune
  command -v npm >/dev/null && run_step "npm cache verify" npm cache verify
  command -v mise >/dev/null && run_step "mise prune (no python)" mise_prune
  command -v brew >/dev/null && run_step "brew cleanup" brew cleanup -s
  command -v docker >/dev/null && run_step "docker build cache >30d" docker_prune

  [ "$DRY_RUN" -eq 1 ] && return 0
  local freed_gb=$(( TOTAL_FREED_KB / 1048576 )) now_gb=$(( $(free_kb) / 1048576 ))
  log "done     freed ${freed_gb} GiB, ${now_gb} GiB free"
  if [ "${#FAILED[@]}" -gt 0 ]; then
    notify "Freed ${freed_gb} GiB. Failed: ${FAILED[*]}. See $LOG"
    return 1
  fi
  notify "Freed ${freed_gb} GiB, ${now_gb} GiB free"
}

# Run main only when executed, so tests can source the functions.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
