#!/bin/bash
# When Service.qml asks Claude for new numbers, with a pretend T3 Code and a
# minute that lasts two seconds. Asks nobody for real. Takes about 15 seconds.
P=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd); R=$(mktemp -d); trap 'rm -rf "$R"' EXIT

# scene <name> <what a check does: ok, fail or same> <look at it: fresh or hover> <last try, or ''>
scene() {
  local T=$R/$1; mkdir -p "$T"/{d,bin,home,state/omarchy-daifuku,run}; chmod 700 "$T/run"
  for i in /usr/share/omarchy/shell/*; do [ "${i##*/}" = shell.qml ] || ln -s "$i" "$T/"; done
  cp -r "$P"/*.qml "$P/i18n" "$T/d/"
  sed '/^function usageAged/,/^}/s/60000/2000/; /^function mayCheck/,/^}/s/60000/2000/' "$P/Model.js" > "$T/d/Model.js"
  sed -i '/function refreshUsage/,/^  }/s/15000/500/; /function freshUsage/,/^  }/s/15000/500/; /function freshUsage/,/^  }/s/60000/2000/' "$T/d/Service.qml"
  for i in feed discover open; do printf '#!/bin/sh\nexec sleep 30\n' > "$T/d/$i.sh"; done
  date -u -d '-1 hour' +%FT%T.%3NZ > "$T/checked"; echo ok > "$T/answer"
  [ -z "$4" ] || printf '%s' "$4" > "$T/state/omarchy-daifuku/usage-tried.json"
  cat > "$T/bin/t3" <<E
#!/bin/bash
[ "\$*" = "usage limits" ] || exit 9
[ -e "$T/gone" ] && { echo '{"accounts":[]}'; exit; }
echo '{"accounts":[{"id":"e:claude_main","driver":"claudeAgent","email":"a@b.c","limits":{"checkedAt":"'\$(cat "$T/checked")'","windows":[{"label":"Session","remainingPercent":30,"resetsAt":"2099-01-01T00:00:00Z","windowDurationMins":300}]}}]}'
E
  cat > "$T/d/refresh_limits.py" <<E
import sys, time, datetime
open("$T/asked", "a").write("%d %s\n" % (time.time() * 1000, sys.argv[1]))
if "$2" == "fail": sys.exit(1)
if "$2" == "same": open("$T/gone", "w")
if "$2" == "ok": open("$T/checked", "w").write(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z")
E
  chmod +x "$T/bin/t3" "$T"/d/*.sh; echo "export PATH=$T/bin:\$PATH" > "$T/home/.bash_profile"
  cat > "$T/shell.qml" <<E
import QtQuick
import Quickshell
import "d"
ShellRoot {
  Service { id: s; notify: false; linked: false }
  Timer { running: true; repeat: true; interval: 250; onTriggered: { s.refreshUsage(); if ("$3" === "fresh") s.freshUsage() } }
  Timer { running: true; interval: 12500; onTriggered: { console.log("SHOWN " + s.usage.map(function(u) { return u.key + u.used }).join()); Qt.quit() } }
}
E
  env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_QPA_PLATFORMTHEME= HOME="$T/home" XDG_STATE_HOME="$T/state" XDG_RUNTIME_DIR="$T/run" \
    timeout 25 quickshell -n -p "$T/shell.qml" --no-color > "$T/log" 2>&1
}
scene works ok fresh '' &
scene fails fail fresh '' &
scene same same fresh '' &
scene closed ok hover '' &
scene restart ok fresh "{\"at\":$(date +%s%3N),\"failed\":2}" &
wait

bad=0
# expect <name> <least> <most checks> <shortest gap in ms>
expect() {
  local f=$R/$1/asked n gap; touch "$f"; n=$(wc -l < "$f")
  gap=$(awk 'NR>1 && (!m || $1-p<m) {m=$1-p} {p=$1} END {print m+0}' "$f")
  if [ "$n" -ge "$2" ] && [ "$n" -le "$3" ] && { [ "$n" -lt 2 ] || [ "$gap" -ge "$4" ]; } && ! grep -qv ' claude_main$' "$f" && grep -q "SHOWN session70" "$R/$1/log" && ! grep -q "d/Service.qml.*Error" "$R/$1/log" && ! grep -rq "a@b" "$R/$1/state"
  then echo "ok    $1: $n checks, ${gap} ms apart at least"; else echo "FAIL  $1: $n checks, $gap ms"; tail -5 "$R/$1/log"; bad=1; fi
}
expect works 3 6 1900
expect fails 2 2 9000
expect same 2 2 9000
expect closed 0 0 0
expect restart 0 0 0
exit $bad
