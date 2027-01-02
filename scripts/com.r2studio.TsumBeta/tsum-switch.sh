#!/system/bin/sh
# Tsum Tsum / LINE account switcher for rooted Android (v7).
# Usage (as root):
#   tsum-switch.sh save <name>     save current account as <name>
#   tsum-switch.sh switch <name>   switch to saved account <name>
#   tsum-switch.sh new <name>      stash current, empty dir for new login
#   tsum-switch.sh list            list saved accounts
#   tsum-switch.sh current         show current account name
#
# v7: external storage dir (/data/media/0/Android/data/<pkg>) is
#     saved/switched too; rm -rf failures keep marker; new checks label.
# v6: new <name> stashes current account and installs an empty
#     data dir (owner/label copied from live dir) for first login.
# v5: every mv in switch/recover is checked; failure rolls back or
#     keeps the switching marker. Leftover .tsum-stash-* blocks switch.
# v4: switch copies target to temp first, renames only after copy
#     succeeds, marker shows switching state (save/switch refuse then,
#     use recover), restorecon -RFD with label check.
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
mkdir -p "$BASE" || exit 1
chmod 700 "$BASE"

check_name() {
  case "$1" in
    ''|*[!A-Za-z0-9_-]*) echo "bad profile name: $1"; exit 1 ;;
  esac
}

stop_apps() {
  for p in $PKGS; do
    am force-stop "$p"
    # copying while the game still writes would save a broken profile
    i=0
    while pidof "$p" >/dev/null; do
      i=$((i+1))
      [ $i -le 10 ] || { echo "$p is still running, aborting"; exit 1; }
      sleep 1
    done
  done
  sleep 1
}

# Both packages must have a CE dir under $1 (a live root or a profile's
# data/ dir); abort otherwise so we never swap half an account.
require_pkgs() {
  for p in $PKGS; do
    [ -d "$1/$p" ] || { echo "missing $1/$p - wrong package name or incomplete profile, aborting"; exit 1; }
  done
}

check_not_switching() {
  case "$(cat "$MARKER" 2>/dev/null)" in
    switching:*) echo "interrupted switch; run recover first"; exit 1 ;;
  esac
}

save_profile() {
  check_name "$1"
  check_not_switching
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
    for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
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
  check_not_switching
  [ -d "$BASE/$1" ] || { echo "no such profile: $1"; exit 1; }
  require_pkgs "$BASE/$1/data"
  require_pkgs /data/data
  for p in $PKGS; do
    for root in /data/data /data/user_de/0 /data/media/0/Android/data; do
      [ -e "$root/.tsum-stash-$p" ] && { echo "leftover stash $root/.tsum-stash-$p; run recover first"; exit 1; }
    done
  done
  cur=$(cat "$MARKER" 2>/dev/null)
  [ "$cur" = "$1" ] && { echo "already on: $1"; exit 0; }
  [ -n "$cur" ] || { echo "current account unknown; run 'save <name>' first so live data is kept"; exit 1; }
  stop_apps
  # 1. copy target to temp names next to live dirs; live data untouched
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
      sub=${pair%%:*}; root=${pair##*:}
      rm -rf "$root/.tsum-tmp-$p"
      if [ -d "$BASE/$1/$sub/$p" ]; then
        cp -a "$BASE/$1/$sub/$p" "$root/.tsum-tmp-$p" || {
          echo "copy failed: $root/$p (live data untouched)"
          for q in $PKGS; do rm -rf "/data/data/.tsum-tmp-$q" "/data/user_de/0/.tsum-tmp-$q" "/data/media/0/Android/data/.tsum-tmp-$q"; done
          exit 1
        }
      fi
    done
  done
  label_before=$(ls -Zd "/data/data/$PKGS" 2>/dev/null | awk '{print $1}')
  echo "switching:$cur->$1:copy" > "$MARKER"
  # 2. rename live -> stash, temp -> live
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
      sub=${pair%%:*}; root=${pair##*:}
      rm -rf "$root/.tsum-stash-$p"
      if [ -d "$root/$p" ]; then
        mv "$root/$p" "$root/.tsum-stash-$p" || { echo "rename live failed: $root/$p; rolling back"; rollback_switch "$cur"; exit 1; }
      fi
      if [ -d "$root/.tsum-tmp-$p" ]; then
        mv "$root/.tsum-tmp-$p" "$root/$p" || { echo "rename temp failed: $root/$p; rolling back"; rollback_switch "$cur"; exit 1; }
      fi
    done
    restorecon -RFD "/data/data/$p" "/data/user_de/0/$p" "/data/media/0/Android/data/$p" 2>/dev/null
  done
  label_after=$(ls -Zd "/data/data/$PKGS" 2>/dev/null | awk '{print $1}')
  if [ -n "$label_before" ] && [ "$label_before" != "$label_after" ]; then
    echo "SELinux label changed ($label_before -> $label_after); rolling back"
    rollback_switch "$cur"
    exit 1
  fi
  require_pkgs /data/data
  echo "switching:$cur->$1:renamed" > "$MARKER"
  # 3. stash becomes cur profile
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
      sub=${pair%%:*}; root=${pair##*:}
      if [ -d "$root/.tsum-stash-$p" ]; then
        mkdir -p "$BASE/$cur/$sub"
        rm -rf "$BASE/$cur/$sub/$p" || { echo "rm old profile failed: $sub/$p; marker kept, run recover"; exit 1; }
        mv "$root/.tsum-stash-$p" "$BASE/$cur/$sub/$p" || { echo "stash failed: $root/$p; marker kept, run recover"; exit 1; }
      fi
    done
  done
  echo "$1" > "$MARKER"
  echo "switched to: $1"
}

rollback_switch() {
  for p in $PKGS; do
    for root in /data/data /data/user_de/0 /data/media/0/Android/data; do
      rm -rf "$root/.tsum-tmp-$p"
      if [ -d "$root/.tsum-stash-$p" ]; then
        rm -rf "$root/$p"
        mv "$root/.tsum-stash-$p" "$root/$p" || echo "rollback rename failed: $root/$p"
      fi
    done
    restorecon -RFD "/data/data/$p" "/data/user_de/0/$p" "/data/media/0/Android/data/$p" 2>/dev/null
  done
  echo "$1" > "$MARKER"
}

recover_switch() {
  state=$(cat "$MARKER" 2>/dev/null)
  case "$state" in
    switching:*:copy)
      cur=${state#switching:}; cur=${cur%%->*}
      echo "interrupted before rename; live data untouched, back to: $cur"
      stop_apps
      rollback_switch "$cur"
      echo "recovered: $cur" ;;
    switching:*:renamed)
      rest=${state#switching:}; cur=${rest%%->*}; target=${rest#*->}; target=${target%:renamed}
      echo "interrupted after rename; finishing switch to: $target"
      stop_apps
      for p in $PKGS; do
        for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
          sub=${pair%%:*}; root=${pair##*:}
          if [ -d "$root/.tsum-stash-$p" ]; then
            mkdir -p "$BASE/$cur/$sub"
            rm -rf "$BASE/$cur/$sub/$p" || { echo "recover rm failed: $sub/$p; marker kept"; exit 1; }
            mv "$root/.tsum-stash-$p" "$BASE/$cur/$sub/$p" || { echo "recover stash failed: $root/$p; marker kept"; exit 1; }
          fi
        done
      done
      echo "$target" > "$MARKER"
      echo "recovered: $target" ;;
    *) echo "no interrupted switch (current: ${state:-unknown})" ;;
  esac
}

new_profile() {
  check_name "$1"
  check_not_switching
  [ -d "$BASE/$1" ] && { echo "profile $1 already exists; use switch"; exit 1; }
  require_pkgs /data/data
  cur=$(cat "$MARKER" 2>/dev/null)
  [ -n "$cur" ] || { echo "current account unknown; run 'save <name>' first"; exit 1; }
  for p in $PKGS; do
    for root in /data/data /data/user_de/0 /data/media/0/Android/data; do
      [ -e "$root/.tsum-stash-$p" ] && { echo "leftover stash $root/.tsum-stash-$p; run recover first"; exit 1; }
    done
  done
  stop_apps
  label_before=$(ls -Zd "/data/data/$PKGS" 2>/dev/null | awk '{print $1}')
  echo "switching:$cur->$1:copy" > "$MARKER"
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
      sub=${pair%%:*}; root=${pair##*:}
      if [ -d "$root/$p" ]; then
        owner=$(stat -c %u:%g "$root/$p") || { echo "cannot read owner: $root/$p"; rollback_switch "$cur"; exit 1; }
        mode=$(stat -c %a "$root/$p") || { echo "cannot read mode: $root/$p"; rollback_switch "$cur"; exit 1; }
        mv "$root/$p" "$root/.tsum-stash-$p" || { echo "rename live failed: $root/$p; rolling back"; rollback_switch "$cur"; exit 1; }
        mkdir "$root/$p" || { echo "mkdir failed: $root/$p; rolling back"; rollback_switch "$cur"; exit 1; }
        chown "$owner" "$root/$p" && chmod "$mode" "$root/$p" || { echo "chown failed: $root/$p; rolling back"; rollback_switch "$cur"; exit 1; }
      fi
    done
    restorecon -RFD "/data/data/$p" "/data/user_de/0/$p" "/data/media/0/Android/data/$p" 2>/dev/null
  done
  label_after=$(ls -Zd "/data/data/$PKGS" 2>/dev/null | awk '{print $1}')
  if [ -n "$label_before" ] && [ "$label_before" != "$label_after" ]; then
    echo "SELinux label changed ($label_before -> $label_after); rolling back"
    rollback_switch "$cur"
    exit 1
  fi
  echo "switching:$cur->$1:renamed" > "$MARKER"
  for p in $PKGS; do
    for pair in "data:/data/data" "user_de:/data/user_de/0" "ext:/data/media/0/Android/data"; do
      sub=${pair%%:*}; root=${pair##*:}
      if [ -d "$root/.tsum-stash-$p" ]; then
        mkdir -p "$BASE/$cur/$sub"
        rm -rf "$BASE/$cur/$sub/$p" || { echo "rm old profile failed: $sub/$p; marker kept, run recover"; exit 1; }
        mv "$root/.tsum-stash-$p" "$BASE/$cur/$sub/$p" || { echo "stash failed: $root/$p; marker kept, run recover"; exit 1; }
      fi
    done
  done
  echo "$1" > "$MARKER"
  echo "empty profile ready: $1 (open the game, log in, then save $1)"
}

case "$1" in
  save)    save_profile "$2" ;;
  switch)  switch_profile "$2" ;;
  recover) recover_switch ;;
  new)     new_profile "$2" ;;
  list)    ls "$BASE" 2>/dev/null | grep -v '^current$' ;;
  current) cat "$MARKER" 2>/dev/null || echo unknown ;;
  *) echo "usage: $0 save|switch|new <name> | recover | list | current"; exit 1 ;;
esac
