#!/system/bin/sh
# Home-screen icon: tsum-icon.sh <profile> [name to show]. Stop the game, switch account, open the game only if the switch worked.
# Termux hands over its own PATH and LD_PRELOAD; use only the phone's own commands (am, cp, mv ...)
unset LD_PRELOAD LD_LIBRARY_PATH; export PATH=/system/bin:/product/bin:/system/xbin:/vendor/bin
# am hands its input and output to Android, which may not touch files here or the terminal: give it a pipe and /dev/null
D=/data/adb/tsum; B=/data/tsum-profiles; LOG=$D/last.log
APP=com.linecorp.LGTMTMG/com.linecorp.LGTMTM.TsumTsum
WHO=${2:-$1}
# a notification that stays, next to the text in the terminal
note() { su -lp 2000 -c "cmd notification post -S bigtext -t 'Tsum 換帳號' tsum-switch '$1'" < /dev/null > /dev/null 2>&1 9>&-; }
fail() { note "沒有換成功，遊戲先不開。打開 Termux 看原因。"; echo; echo "沒有切換成功，遊戲先不開。"; echo "原因：$1"; echo; echo "把這個畫面傳給 Claude 看。"; exit 1; }
echo; echo; echo; echo   # keep the text below the floating buttons
[ "$(id -u)" = 0 ] || fail "沒有 root 權限"
case "$1" in ""|*[!A-Za-z0-9_-]*) fail "帳號名稱不對" ;; esac
case "$WHO" in *[!A-Za-z0-9_-]*) WHO=$1 ;; esac
# closing the terminal must not stop a switch half way
trap '' HUP INT TERM
# (9>&9: this shell hides fd 9 from commands otherwise)
# the lock goes away by itself when this script ends, even if it is killed
exec 9> $D/lock
flock -n 9 9>&9 || { echo "正在切換中，請等它跑完。"; sleep 3; exit 0; }
cur=$(cat $B/current 2>/dev/null)
case "$cur" in
  "") fail "不知道現在是哪個帳號" ;;
  switching:*) fail "上一次切換沒有做完（$cur）" ;;
esac
if [ "$cur" != "$1" ]; then
  [ -d "$B/$1/data" ] || [ -d "$B/.ready-$1/data" ] || fail "找不到這個帳號的存檔"
  echo "切換中，大約要 2 分鐘，好了會自動開遊戲。"
  note "正在換成 $WHO，大約 2 分鐘，先不要開遊戲。"
  out=$(/system/bin/sh $D/tsum-switch.sh switch "$1" < /dev/null 2>&1 9>&-)
  rc=$?
  echo "$out" > $LOG
  [ $rc = 0 ] && [ "$(cat $B/current)" = "$1" ] || fail "$(tail -n 3 $LOG)"
fi
echo "好了，開遊戲。"
note "現在是 $WHO 的帳號。"
out=$(am start -n $APP < /dev/null 2>&1 9>&-) || fail "帳號換好了，但遊戲打不開。$out"
