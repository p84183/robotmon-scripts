#!/system/bin/sh
# Tsum Tsum / LINE account switcher for rooted Android (v3).
# Usage (as root):
#   tsum-switch.sh save <name>     save current account as <name>
#   tsum-switch.sh switch <name>   switch to saved account <name>
#   tsum-switch.sh list            list saved accounts
#   tsum-switch.sh current         show current account name
#
# v3: game package only (no LINE app on this phone; login is via browser);
#     save refuses to overwrite a different existing profile.
# v2 fixes over v1:
# - device-encrypted data is /data/user_de/0/<pkg>, not /data/user_de/<pkg>
#   (v1 silently skipped it, leaving the other account's DE data live)
# - preflight: both packages' live dirs (and, for switch, the target
#   profile's dirs) must exist before anything is moved or deleted;
#   a wrong package name now aborts instead of "succeeding" empty
# - switch refuses to delete live data when the current account is unknown
# - save copies to a temp dir first; the old profile is only replaced
#   after the copy completes

PKGS="com.linecorp.LGTMTMG"
BASE=/data/tsum-profiles
MARKER=$BASE/current

[ "$(id -u)" = "0" ] || { echo "run as root (su)"; exit 1; }
# profiles hold login state: root only
mkdir -p "$BASE" && chmod 700 "$BASE" || exit 1

check_name() {
  case "$1" in
    ''|*[!A-Za-z0-9_-]*) echo "bad profile name: $1"; exit 1 ;;
  esac
}

stop_apps() {
  for p in $PKGS; do am force-stop "$p"; done
  sleep 1
}

# Both packages must have a CE dir under $1 (a live root or a profile's
# data/ dir); abort otherwise so we never swap half an account.
require_pkgs() {
  for p in $PKGS; do
    [ -d "$1/$p" ] || { echo "missing $1/$p - wrong package name or incomplete profile, aborting"; exit 1; }
  done
}

save_profile() {
  check_name "$1"
  cur=$(cat "$MARKER" 2>/dev/null)
  if [ -d "$BASE/$1" ] && [ "$cur" != "$1" ]; then
    echo "profile $1 already exists and current is ${cur:-unknown}; refusing to overwrite"
    exit 1
  fi
  require_pkgs /data/data
  stop_apps
  tmp="$BASE/.tmp-$1"
  rm -rf "$tmp"
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0"; do
      sub=${pair%%:*}; root=${pair##*:}
      if [ -d "$root/$p" ]; then
        mkdir -p "$tmp/$sub"
        cp -a "$root/$p" "$tmp/$sub/$p" || { echo "copy failed: $root/$p"; rm -rf "$tmp"; exit 1; }
      fi
    done
  done
  require_pkgs "$tmp/data"
  rm -rf "$BASE/$1"
  mv "$tmp" "$BASE/$1" || exit 1
  echo "$1" > "$MARKER"
  echo "saved current account as: $1"
}

switch_profile() {
  check_name "$1"
  [ -d "$BASE/$1" ] || { echo "no such profile: $1"; exit 1; }
  require_pkgs "$BASE/$1/data"
  require_pkgs /data/data
  cur=$(cat "$MARKER" 2>/dev/null)
  [ "$cur" = "$1" ] && { echo "already on: $1"; exit 0; }
  [ -n "$cur" ] || { echo "current account unknown; run 'save <name>' first so live data is kept"; exit 1; }
  stop_apps
  # stash live data back into its profile
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0"; do
      sub=${pair%%:*}; root=${pair##*:}
      if [ -d "$root/$p" ]; then
        mkdir -p "$BASE/$cur/$sub"
        rm -rf "$BASE/$cur/$sub/$p"
        mv "$root/$p" "$BASE/$cur/$sub/$p" || { echo "stash failed: $root/$p"; exit 1; }
      fi
    done
  done
  # install target profile (copy, keep profile intact)
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0"; do
      sub=${pair%%:*}; root=${pair##*:}
      if [ -d "$BASE/$1/$sub/$p" ]; then
        cp -a "$BASE/$1/$sub/$p" "$root/$p" || { echo "install failed: $root/$p"; exit 1; }
      fi
    done
    restorecon -R "/data/data/$p" "/data/user_de/0/$p" 2>/dev/null
  done
  require_pkgs /data/data
  echo "$1" > "$MARKER"
  echo "switched to: $1"
}

case "$1" in
  save)    save_profile "$2" ;;
  switch)  switch_profile "$2" ;;
  list)    ls "$BASE" 2>/dev/null | grep -v '^current$' ;;
  current) cat "$MARKER" 2>/dev/null || echo unknown ;;
  *) echo "usage: $0 save|switch <name> | list | current"; exit 1 ;;
esac
