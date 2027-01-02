#!/system/bin/sh
# Tsum Tsum / LINE account switcher for rooted Android.
# Usage (as root):
#   tsum-switch.sh save <name>     save current account as <name>
#   tsum-switch.sh switch <name>   switch to saved account <name>
#   tsum-switch.sh list            list saved accounts
#   tsum-switch.sh current         show current account name

PKGS="jp.naver.line.android com.linecorp.LGTMTMG"
BASE=/data/tsum-profiles
MARKER=$BASE/current

[ "$(id -u)" = "0" ] || { echo "run as root (su)"; exit 1; }
mkdir -p "$BASE"

stop_apps() {
  for p in $PKGS; do am force-stop "$p"; done
  sleep 1
}

# Move one package's data dirs between live location and profile dir.
# $1 = from dir, $2 = to dir, $3 = package
move_pkg() {
  for sub in data user_de; do
    src="$1/$sub/$3"
    dst="$2/$sub/$3"
    if [ -d "$src" ]; then
      mkdir -p "$2/$sub"
      rm -rf "$dst"
      mv "$src" "$dst" || return 1
    fi
  done
}

save_profile() {
  name=$1
  [ -n "$name" ] || { echo "usage: save <name>"; exit 1; }
  stop_apps
  for p in $PKGS; do
    for sub in data user_de; do
      if [ -d "/data/$sub/$p" ]; then
        mkdir -p "$BASE/$name/$sub"
        rm -rf "$BASE/$name/$sub/$p"
        cp -a "/data/$sub/$p" "$BASE/$name/$sub/$p" || { echo "copy failed: $p"; exit 1; }
      fi
    done
  done
  echo "$name" > "$MARKER"
  echo "saved current account as: $name"
}

switch_profile() {
  name=$1
  [ -n "$name" ] || { echo "usage: switch <name>"; exit 1; }
  [ -d "$BASE/$name" ] || { echo "no such profile: $name"; exit 1; }
  cur=$(cat "$MARKER" 2>/dev/null)
  [ "$cur" = "$name" ] && { echo "already on: $name"; exit 0; }
  stop_apps
  # stash current live data back into its profile (if we know its name)
  if [ -n "$cur" ]; then
    for p in $PKGS; do
      move_pkg /data "$BASE/$cur" "$p" || { echo "stash failed: $p"; exit 1; }
    done
  else
    echo "warning: current account unknown, live data will be replaced"
    for p in $PKGS; do rm -rf "/data/data/$p" "/data/user_de/0/$p"; done
  fi
  # install target profile as live data (copy, keep profile intact)
  for p in $PKGS; do
    for sub in data user_de; do
      if [ -d "$BASE/$name/$sub/$p" ]; then
        mkdir -p "/data/$sub"
        cp -a "$BASE/$name/$sub/$p" "/data/$sub/$p" || { echo "install failed: $p"; exit 1; }
      fi
    done
    restorecon -R "/data/data/$p" "/data/user_de/0/$p" 2>/dev/null
  done
  echo "$name" > "$MARKER"
  echo "switched to: $name"
}

case "$1" in
  save)    save_profile "$2" ;;
  switch)  switch_profile "$2" ;;
  list)    ls "$BASE" 2>/dev/null | grep -v '^current$' ;;
  current) cat "$MARKER" 2>/dev/null || echo unknown ;;
  *) echo "usage: $0 save|switch <name> | list | current"; exit 1 ;;
esac
