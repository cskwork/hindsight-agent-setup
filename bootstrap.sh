#!/usr/bin/env bash
# One-line install (macOS / Linux):
#   curl -fsSL https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.sh | bash
# See what would change first:
#   curl -fsSL https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.sh | bash -s -- --dry-run
# Downloads the latest scripts into ~/.hindsight/setup and runs install.sh. No git needed.
# A dry run uses a temporary folder instead and removes it.
set -euo pipefail

# A function, so that a download cut off half way runs nothing.
main() {
  local repo="cskwork/hindsight-agent-setup" dry_run="${HINDSIGHT_DRY_RUN:-0}" arg
  DEST="$HOME/.hindsight/setup"
  case "$dry_run" in
    0|1) ;;
    *) echo "ERROR: HINDSIGHT_DRY_RUN must be 0 or 1, not '$dry_run'. Nothing was changed." >&2; exit 1 ;;
  esac
  for arg in "$@"; do
    case "$arg" in --dry-run|-h|--help) dry_run=1 ;; esac
  done
  if [ "$dry_run" = 1 ]; then
    DEST="$(mktemp -d)"
    trap 'rm -rf "$DEST"' EXIT
  fi

  mkdir -p "$DEST"
  curl -fsSL "https://github.com/$repo/archive/refs/heads/main.tar.gz" | tar xz -C "$DEST" --strip-components 1
  chmod +x "$DEST"/*.sh
  HINDSIGHT_BOOTSTRAP=1 "$DEST/install.sh" "$@"
}

main "$@"
