#!/usr/bin/env bash
#create_analyst_user.sh
#Automates creation of an Analyst account per institution procedures.
#Usage: sudo ./create_analyst_user.sh USERNAME "Full Name"
#Example: sudo ./create_analyst_user.sh jdoe "John Doe"

# Created by Brenden Sheehan for testing in the lab environment
# 10/01/2025 - 10/09/2025
# Assignment: New User Accounts Bash Script
# Version 0.4

set -Eeuo pipefail
IFS=$'\n\t'

#Tunables (defaults / "environment" for the script)
DEFAULT_PASS='welcome1'
DEFAULT_SHELL='/bin/bash'
ANALYST_GROUP='analyst'
ACCOUNTS_LIST='/scripts/userAccounts.txt'
JOB_LOG='/var/log/new_user_accounts.log'
PROJECTS_TARGET='/home/Projects'
SCRIPTS_DIR='/scripts'  # Made tunable if env changes
LOG_DATE_FMT='+%Y-%m-%dT%H:%M:%S%z'  # Portable ISO-like format

log() { printf '%s | %s\n' "$(date "$LOG_DATE_FMT")" "$*" | tee -a "$JOB_LOG" >/dev/null; }

usage() {
  cat <<EOF
Usage: sudo $0 USERNAME "Full Name"
Creates a new Analyst user with required directories, permissions, and logs.
EOF
  exit 1
}

require_root() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo "ERROR: Please run as root (use sudo)." >&2
    exit 1
  fi
}

ensure_group() {
  if ! getent group "$ANALYST_GROUP" >/dev/null; then
    groupadd "$ANALYST_GROUP"
    log "Created group: $ANALYST_GROUP"
  fi
}

ensure_paths() {
  install -d -m 755 "$SCRIPTS_DIR"
  touch "$ACCOUNTS_LIST"
  install -d -m 755 "$(dirname "$JOB_LOG")"
  touch "$JOB_LOG"
}

set_password_and_expire() {
  local user="$1"
  local success=0
  if command -v chpasswd >/dev/null 2>&1; then
    echo "$user:$DEFAULT_PASS" | chpasswd && success=1
  else
    printf '%s\n%s\n' "$DEFAULT_PASS" "$DEFAULT_PASS" | passwd "$user" && success=1
  fi
  if [[ $success -ne 1 ]]; then
    log "WARN: Failed to set password for $user; manual intervention may be needed"
  fi
  #Unlock if locked, and force rotation at next login
  passwd -u "$user" 2>/dev/null || log "WARN: Failed to unlock $user"
  chage -d 0 "$user" || log "WARN: Failed to set chage for $user"
  passwd -e "$user" || log "WARN: Failed to expire password for $user"
}

create_or_update_user() {
  local user="$1" fullname="$2"

  if getent passwd "$user" >/dev/null; then
    usermod -a -G "$ANALYST_GROUP" "$user"
    chsh -s "$DEFAULT_SHELL" "$user" || true
    log "User existed; ensured group/shell: $user"
  else
    useradd -m -c "$fullname" -s "$DEFAULT_SHELL" -G "$ANALYST_GROUP" "$user"
    log "Created user: $user ($fullname)"
  fi
  set_password_and_expire "$user"
}

setup_home() {
  local user="$1"
  local home_dir
  home_dir="$(getent passwd "$user" | cut -d: -f6)"

  #Ensure global Projects target exists (group sticky for shared collab if needed)
  if [[ ! -e "$PROJECTS_TARGET" ]]; then
    install -d -m 2775 -o root -g "$ANALYST_GROUP" "$PROJECTS_TARGET"
    log "Created global projects dir: $PROJECTS_TARGET"
  fi
  # Quick check: Ensure target is group-writable
  if [[ ! -w "$PROJECTS_TARGET" || ! -G "$PROJECTS_TARGET" ]]; then
    log "WARN: $PROJECTS_TARGET may not be group-writable; check permissions"
  fi

  #Symlink Projects -> /home/Projects inside user's home
  ln -sfn "$PROJECTS_TARGET" "$home_dir/Projects"
  chown -h "$user:$ANALYST_GROUP" "$home_dir/Projects"

  #Required directories
  install -d -m 700 -o "$user" -g "$ANALYST_GROUP" "$home_dir/Daily_Records"
  install -d -m 750 -o "$user" -g "$ANALYST_GROUP" "$home_dir/Share"
  install -d -m 700 -o "$user" -g "$ANALYST_GROUP" "$home_dir/Documents"

  #README in Daily_Records (exact procedure text)
  cat > "$home_dir/Daily_Records/README.txt" <<'EOF'
Daily drops will be placed in the folder of the most up to date financial records for the institution. It is their responsibility to rename them monthly, so they are not to be overwritten.
EOF
  chown "$user:$ANALYST_GROUP" "$home_dir/Daily_Records/README.txt"
  chmod 600 "$home_dir/Daily_Records/README.txt"

  #Ownership sanity
  chown -R "$user:$ANALYST_GROUP" "$home_dir/Daily_Records" "$home_dir/Share" "$home_dir/Documents"

  #Consolidated log for created paths (file names, user, and timestamp via log())
  local files_created=("$home_dir"/{Projects,Daily_Records,Daily_Records/README.txt,Share,Documents})
  log "files=${files_created[*]} | user=$user | script=$(basename "$0")"

  #Append to master accounts list
  echo "$user" >> "$ACCOUNTS_LIST"
  log "Appended to $ACCOUNTS_LIST: $user"
}

main() {
  require_root
  [[ $# -ge 1 ]] || usage
  local user="$1"
  local fullname="${2:-$1}"

  ensure_group
  ensure_paths
  create_or_update_user "$user" "$fullname"
  setup_home "$user"

  echo "Analyst user '$user' provisioned."
  echo "Default shell: $DEFAULT_SHELL"
  echo "Password set to '$DEFAULT_PASS' and forced to change at next login"
  echo "Logged to: $JOB_LOG"
  echo "Accounts list: $ACCOUNTS_LIST"
  echo "Note: For a directory to be 'readable by group', it also needs execute (x) to traverse; hence Share is 750."
}

main "$@"