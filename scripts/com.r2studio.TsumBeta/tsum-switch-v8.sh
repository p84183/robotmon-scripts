#!/system/bin/sh
# Tsum Tsum account switcher for rooted Android (v8).
# Usage (as root):
#   tsum-switch.sh switch <name>    change to a stored account
#   tsum-switch.sh new <name>       empty account for a first login
#   tsum-switch.sh recover [back]   finish (or undo) an interrupted switch
#   tsum-switch.sh backup           copy the current account, without the assets (one copy per account)
#   tsum-switch.sh restore <name>   put that copy back as the stored account (not the one in use)
#   tsum-switch.sh list | current
#
# v8: an account is three folders. Switching only renames them: the account in use lives in the
#     game's own folders, every other one in $BASE/<name>. Each exists once, so where a folder is
#     tells how far a switch got. files/gameres + gameres2 (the assets, always together) are
#     shared and follow the account in use.
#     The game's folders are encrypted and $BASE is not. An encrypted folder can be renamed out and
#     back in, but a plain one (made by cp) can not: such an account is copied in first, as v7 did.
# Nothing here deletes an account: what is in the way goes to $BASE/.old-*.

# callers such as Termux bring their own commands along
unset LD_PRELOAD LD_LIBRARY_PATH; export PATH=/system/bin:/product/bin:/system/xbin:/vendor/bin

P=com.linecorp.LGTMTMG
BASE=/data/tsum-profiles
MARKER=$BASE/current
SLOTS="data user_de ext"
ASSETS="gameres gameres2"

die() { echo "$1"; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root (su)"
mkdir -p "$BASE" && chmod 700 "$BASE" || exit 1

root() { case $1 in data) echo /data/data ;; user_de) echo /data/user_de/0 ;; ext) echo /data/media/0/Android/data ;; esac; }
live() { echo "$(root $1)/$P"; }
store() { echo "$BASE/$1/$2/$P"; }
check_name() { case "$1" in ''|*[!A-Za-z0-9_-]*) die "bad profile name: $1" ;; esac; }
set_marker() { echo "$1" > "$BASE/.current.new" && mv -f "$BASE/.current.new" "$MARKER" && sync; }
encrypted() { case "$(lsattr -d "$1" 2>/dev/null | cut -d' ' -f1)" in *E*) return 0 ;; esac; return 1; }
label() { ls -Zd "$(live data)" "$(live user_de)" 2>/dev/null | cut -d' ' -f1; }
relabel() { restorecon -RFD "$(live data)" "$(live user_de)" "$(live ext)" 2>/dev/null; }
# the only things ever deleted: unfinished copies and test folders, by name
drop_tmp() { for s in $SLOTS; do r=$(root $s); rm -rf "${r:?}/.tsum-tmp-${P:?}"; done; }
drop_conv() { rm -rf "${BASE:?}"/.conv-*; }
drop_ready() { rm -rf "${BASE:?}/.ready-${1:?}"; }

# rename only: never into an existing folder, never a silent copy
ren() {
  [ -e "$2" ] && { echo "already there: $2"; return 1; }
  was=$(stat -c %i "$1") && mkdir -p "${2%/*}" && mv "$1" "$2" || { echo "rename failed: $1"; return 1; }
  [ "$(stat -c %i "$2")" = "$was" ] || { echo "copied instead of renamed: $2"; return 1; }
}
# ren to the first free .old-* name
aside() {
  n=1; while [ -e "$BASE/.old-$2.$n" ]; do n=$((n+1)); done
  ren "$1" "$BASE/.old-$2.$n"
}

# A waiting background job can start the game again right after it is stopped, and that process
# holds on to the folders it started with. So: gone for two looks in a row, a second apart.
stop_game() {
  i=0; quiet=0
  am force-stop $P < /dev/null 2>&1 | cat
  while [ $quiet -lt 2 ]; do
    i=$((i+1)); [ $i -le 15 ] || { echo "the game keeps running"; return 1; }
    sleep 1
    if pidof $P > /dev/null; then quiet=0; am force-stop $P < /dev/null 2>&1 | cat; else quiet=$((quiet+1)); fi
  done
}
# started while folders were moving: it has the wrong ones, so it must not be the one the player sees
stop_late() {
  if pidof $P > /dev/null; then echo "the game started during the switch; stopping it"; stop_game; fi
}

# everything that must hold before anything is moved
start() {
  case "$cur" in
    '') die "current account unknown" ;;
    switching:*) die "interrupted switch; run recover first" ;;
  esac
  for s in data user_de; do [ -d "$(live $s)" ] || die "missing $(live $s)"; done
  for s in $SLOTS; do [ -e "$(root $s)/.tsum-stash-$P" ] && die "left over from v7: $(root $s)/.tsum-stash-$P"; done
  stop_game || exit 1
  # an account that was being built when something stopped
  drop_tmp; drop_conv
}

# empty folder with the same owner and mode
like() {
  o=$(stat -c %u:%g "$1") && m=$(stat -c %a "$1") && mkdir "$2" && chown "$o" "$2" && chmod "$m" "$2" || { echo "cannot make $2"; return 1; }
}
# Build .conv-<name> inside the encrypted folders, then give it its final name in one step.
# build <name> copy|empty
build() {
  for s in $SLOTS; do
    t=$(root $s)/.tsum-tmp-$P; from=$(store $1 $s)
    if [ $2 = copy ]; then
      [ -d "$from" ] || continue
      cp -a "$from" "$t" || { echo "copy failed: $from"; return 1; }
    else
      [ -d "$(live $s)" ] || continue
      like "$(live $s)" "$t" || return 1
      if [ $s = data ]; then like "$(live data)/files" "$t/files" || return 1; fi
    fi
    ren "$t" "$BASE/.conv-$1/$s/$P" || return 1
  done
  # cp and mkdir do not set the label; that is done once it is in place
  echo > "$BASE/.conv-$1/relabel" && ren "$BASE/.conv-$1" "$BASE/.ready-$1"
}
put_ready() {
  [ -d "$BASE/.ready-$1" ] || return 0
  if [ -d "$BASE/$1" ]; then aside "$BASE/$1" "$1" || return 1; fi
  ren "$BASE/.ready-$1" "$BASE/$1"
}

# settle <in> <out>: make <in> the account in use and <out> a stored one, from any half-way state
settle() {
  for s in $SLOTS; do
    l=$(live $s); a=$(store $1 $s); b=$(store $2 $s)
    if [ -e "$a" ]; then
      if [ ! -e "$b" ]; then ren "$l" "$b" || return 1
      # both stored: a folder here now is an empty one Android made while restarting
      elif [ -e "$l" ]; then aside "$l" "empty-$s" || return 1; fi
      ren "$a" "$l" || return 1
    elif [ -e "$b" ]; then [ -e "$l" ] || { echo "missing $l"; return 1; }
    elif [ $s != ext ] || [ -e "$l" ]; then echo "cannot tell whose folder this is: $l"; return 1; fi
  done
  for g in $ASSETS; do
    a=$(store $2 data)/files/$g; l=$(live data)/files/$g
    if [ -e "$a" ]; then ren "$a" "$l" || return 1; fi
  done
  if [ -e "$BASE/$1/relabel" ] || [ "$(label)" != "$want" ]; then
    relabel; [ "$(label)" = "$want" ] || { echo "wrong SELinux label"; return 1; }
    rm -f "${BASE:?}/${1:?}/relabel"
  fi
  sync
}

do_switch() {
  to=$1
  # the same account from v7 or a full save: there must be one of each
  for s in $SLOTS; do
    if [ -e "$(store $cur $s)" ]; then aside "$BASE/$cur" "$cur" || exit 1; break; fi
  done
  # one set of assets: keep the one in use, unless it has none
  if [ -e "$(live data)/files/gameres/list.txt" ]; then extra=$(store $to data); else extra=$(live data); fi
  for g in $ASSETS; do
    if [ -e "$extra/files/$g" ]; then aside "$extra/files/$g" "$g" || exit 1; fi
  done
  # a plain folder can not be renamed in
  for s in $SLOTS; do
    f=$(store $to $s)
    if [ -d "$f" ] && encrypted "$(root $s)" && ! encrypted "$f"; then
      echo "stored by copying; copying it in first (slower)"
      build "$to" copy && put_ready "$to" || exit 1
      break
    fi
  done
  # shared storage can be missing on one side: give that side an empty one
  l=$(live ext); f=$(store $to ext); t=$(root ext)/.tsum-tmp-$P
  if [ -d "$l" ] && [ ! -d "$f" ]; then like "$l" "$t" && ren "$t" "$f" || exit 1
  elif [ -d "$f" ] && [ ! -d "$l" ]; then like "$f" "$t" && ren "$t" "$l" || exit 1; fi
  # try both directions with an empty folder before touching an account
  for s in $SLOTS; do
    t=$(root $s)/.tsum-tmp-$P; p=$BASE/.conv-probe/$s
    mkdir "$t" && ren "$t" "$p" && ren "$p" "$t" && rmdir "$t" || die "renaming does not work here; nothing was changed"
  done

  if pidof $P > /dev/null; then stop_game || exit 1; fi
  # recover needs the right label too
  want=$(label); echo "$want" > "$BASE/.label"
  set_marker "switching:$cur->$to" || die "cannot write $MARKER"
  if settle "$to" "$cur" && stop_late; then set_marker "$to" && echo "switched to: $to" && exit 0; fi
  echo "going back to $cur"
  if settle "$cur" "$to" && set_marker "$cur"; then echo "back on $cur, nothing was lost"; else echo "stopped half way; run recover"; fi
  exit 1
}

switch_profile() {
  check_name "$1"
  [ "$cur" = "$1" ] && { echo "already on $1"; exit 0; }
  start
  put_ready "$1" || exit 1
  for s in data user_de; do [ -d "$(store $1 $s)" ] || die "no complete account stored as $1"; done
  do_switch "$1"
}

new_profile() {
  check_name "$1"
  if [ "$cur" = "$1" ] || [ -d "$BASE/$1" ] || [ -d "$BASE/.ready-$1" ]; then die "$1 already exists; use switch"; fi
  start
  build "$1" empty && put_ready "$1" || exit 1
  do_switch "$1"
}

recover_switch() {
  case "$cur" in
    switching:*:*) die "started by v7; use its recover" ;;
    switching:*) ;;
    *) echo "no interrupted switch (current: ${cur:-unknown})"; exit 0 ;;
  esac
  pair=${cur#switching:}; from=${pair%%->*}; to=${pair##*->}
  check_name "$from"; check_name "$to"
  stop_game || exit 1
  want=$(cat "$BASE/.label") && [ -n "$want" ] || die "missing $BASE/.label"
  if [ "$1" = back ]; then x=$from; from=$to; to=$x; fi
  settle "$to" "$from" && stop_late && set_marker "$to" || die "recover stopped; try: recover, or recover back"
  echo "now on: $to"
}

copy_without_assets() {
  like "$1" "$2" || return 1
  for e in "$1"/* "$1"/.[!.]* "$1"/..?*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    case "$3/${e##*/}" in
      files/gameres|files/gameres2) ;;
      data/files) ;;
      *) cp -a "$e" "$2/" || return 1 ;;
    esac
  done
}
backup_current() {
  start
  t=$BASE/.conv-backup; mkdir "$t" || exit 1
  for s in $SLOTS; do
    [ -d "$(live $s)" ] || continue
    mkdir "$t/$s" && copy_without_assets "$(live $s)" "$t/$s/$P" $s || die "backup failed"
  done
  copy_without_assets "$(live data)/files" "$t/data/$P/files" files || die "backup failed"
  # the new copy is complete before the old one goes
  rm -rf "${BASE:?}/.backup-${cur:?}"
  ren "$t" "$BASE/.backup-$cur" || exit 1
  echo "backed up: $cur (not encrypted, holds the login)"
}
restore_profile() {
  check_name "$1"
  [ "$cur" = "$1" ] && die "$1 is in use; switch to another account first"
  [ -d "$BASE/.backup-$1/data" ] || die "no backup of $1"
  start
  drop_ready "$1"
  cp -a "$BASE/.backup-$1" "$BASE/.conv-$1" && ren "$BASE/.conv-$1" "$BASE/.ready-$1" && put_ready "$1" || die "restore failed"
  echo "restored: $1"
}

case "$1" in
  list) ls "$BASE" | grep -v '^current$'; exit 0 ;;
  current) cat "$MARKER" 2>/dev/null || echo unknown; exit 0 ;;
  switch|new|recover|backup|restore) ;;
  save) die "v8 has no save: use backup" ;;
  *) die "usage: $0 switch|new|restore <name> | recover [back] | backup | list | current" ;;
esac
# a closed terminal must not stop it half way; one at a time
trap '' HUP INT TERM
exec 8> "$BASE/.lock"
flock -n 8 8>&8 || die "another switch is running"
cur=$(cat "$MARKER" 2>/dev/null)
case "$1" in
  switch)  switch_profile "$2" ;;
  new)     new_profile "$2" ;;
  recover) recover_switch "$2" ;;
  backup)  backup_current ;;
  restore) restore_profile "$2" ;;
esac
