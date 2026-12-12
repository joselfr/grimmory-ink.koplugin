#!/bin/sh
# Screenshots of Grimmory Ink against the FAKE server (tests/fakeserver): no real library, no
# credentials, nothing sent anywhere. Runs the real desktop KOReader on a virtual screen.
#
#   sh tests/ko/shots.sh [work_folder]
#
# Env: SHOTS_W / SHOTS_H / SHOTS_DPI  screen size (default 1072x1448 at 300 dpi: Kindle Paperwhite 3)
#      SHOTS_SET=short                only the first screens
#      SHOTS_LANG=fr                  KOReader language
# Pictures end up in <work_folder>/out.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${1:-/tmp/grimmory-shots}"
HOME_T="$WORK/kohome"
OUT="$WORK/out"

rm -rf "$WORK"
mkdir -p -m 700 "$WORK" "$HOME_T/plugins" "$HOME_T/settings" "$HOME_T/books" "$OUT" "$WORK/fakecache"

cp -r "$ROOT/grimmory-ink.koplugin" "$HOME_T/plugins/"
cp -r "$ROOT/tests/ko/shots.koplugin" "$HOME_T/plugins/"

# Fake server on a free local port.
PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 "$ROOT/tests/fakeserver/server.py" --port "$PORT" --cache "$WORK/fakecache" --slow 700 > "$WORK/fakeserver.log" 2>&1 &
FAKE_PID=$!
trap 'kill $FAKE_PID 2>/dev/null || true' EXIT INT TERM
for _ in 1 2 3 4 5 6 7 8 9 10; do
    curl -s -o /dev/null "http://127.0.0.1:$PORT/api/v1/libraries" && break
    sleep 0.5
done

python3 -I - "$HOME_T" "$PORT" "${SHOTS_LANG:-}" <<'PYEOF'
import sys
home, port, lang = sys.argv[1:4]
def lua(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'
with open(home + "/settings/grimmory_ink.lua", "w") as f:
    f.write("return {\n")
    f.write('    ["base_url"] = %s,\n' % lua("http://127.0.0.1:" + port))
    f.write('    ["username"] = "reader",\n')
    f.write('    ["password"] = "demo",\n')
    f.write('    ["sync_progress"] = true,\n')
    f.write('    ["books_dir"] = %s,\n' % lua(home + "/books"))
    f.write("}\n")
with open(home + "/settings.reader.lua", "w") as f:
    f.write("return {\n")
    f.write('    ["quickstart_shown_version"] = 202607010000,\n')
    f.write('    ["start_with"] = "filemanager",\n')
    f.write('    ["home_dir"] = %s,\n' % lua(home + "/books"))
    f.write('    ["plugins_disabled"] = {},\n')
    if lang:
        f.write('    ["language"] = %s,\n' % lua(lang))
    f.write("}\n")
PYEOF

export KO_HOME="$HOME_T"
export SHOTS_OUT="$OUT" SHOTS_SET="${SHOTS_SET:-all}"
export EMULATE_READER_W="${SHOTS_W:-1072}" EMULATE_READER_H="${SHOTS_H:-1448}" EMULATE_READER_DPI="${SHOTS_DPI:-300}"
export LC_ALL=en_US.UTF-8

# Virtual screen: nothing shows up on your desktop.
timeout "${SHOTS_TIMEOUT:-240}" xvfb-run -a -s "-screen 0 2200x2200x24" \
    env -u WAYLAND_DISPLAY SDL_VIDEODRIVER=x11 /usr/bin/koreader > "$OUT/koreader.out" 2>&1 || echo "koreader exited with code $?" >> "$OUT/koreader.out"

echo "== log"
cat "$OUT/shots.log" 2>/dev/null || echo "(no log)"
echo "== pictures"
ls "$OUT"/*.png 2>/dev/null | sed 's#.*/##' || true
echo "== end: $(cat "$OUT/DONE" 2>/dev/null || echo 'scenario not finished')"
