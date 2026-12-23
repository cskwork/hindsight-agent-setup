#!/usr/bin/env bash
# Lists the settings backups made by install.sh and uninstall.sh, and puts one back.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"

usage() {
  cat <<'EOT'
Usage: restore.sh                       List the backups.
       restore.sh <backup> [--dry-run]  Put the files of one backup back.

Whole files are replaced, so later edits to them are undone too.
The current files are backed up first.
EOT
}

STAMP=""
read_dry_run
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; fail "Unknown option: $1" ;;
    *) [ -z "$STAMP" ] || { usage >&2; fail "Give one backup only"; }; STAMP="$1" ;;
  esac
  shift
done

all_stamps() {
  local file copy
  for file in "${AGENT_FILES[@]}"; do
    for copy in "$file.$BACKUP_MARK"-*; do
      [ ! -e "$copy" ] || printf '%s\n' "${copy##*"$BACKUP_MARK"-}"
    done
  done | sort -ru
}

list_backups() {
  local stamp reason stamps
  stamps="$(all_stamps)"
  if [ -z "$stamps" ]; then
    say "No backups yet. The installer makes one before it changes a settings file."
    return 0
  fi
  say "Backups, newest first"
  while IFS= read -r stamp; do
    reason="$(awk -v stamp="$stamp" '$1 == stamp { sub(/^[^ ]+ /, ""); print; exit }' "$BACKUP_LOG" 2>/dev/null || true)"
    note "$stamp   $(backups_of "$stamp" | wc -l | tr -d ' ') files   ${reason:-made by an earlier version}"
  done <<< "$stamps"
  printf '\nPut one back:\n   %s <backup>\n' "$(tilde "$HERE/restore.sh")"
}

if [ -z "$STAMP" ]; then list_backups; exit 0; fi

[[ "$STAMP" =~ ^[0-9]{14}$ ]] || fail "'$STAMP' is not a backup. Run restore.sh without arguments to list them"
FILES="$(backups_of "$STAMP")"
[ -n "$FILES" ] || fail "There is no backup $STAMP. Run restore.sh without arguments to list them"

CHANGED=()
say "Backup $STAMP"
while IFS= read -r file; do
  if cmp -s "$file" "$file.$BACKUP_MARK-$STAMP"; then
    note "same      $(tilde "$file")"
  else
    note "replace   $(tilde "$file")"
    CHANGED+=("$file")
  fi
done <<< "$FILES"

if [ ${#CHANGED[@]} -eq 0 ]; then say "Every file already matches this backup."; exit 0; fi
if [ "$DRY_RUN" = 1 ]; then say "Dry run finished. Nothing was changed."; exit 0; fi

say "Backing up the current files"
backup_all "before restore"
for file in "${CHANGED[@]}"; do
  cp -p "$file.$BACKUP_MARK-$STAMP" "$file" || fail "Could not write $(tilde "$file")"
done
say "Restored ${#CHANGED[@]} files. Start new agent sessions to use them."
