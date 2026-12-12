#!/bin/sh
# Runs the REAL desktop KOReader on a virtual screen sized like the Paperwhite 3,
# with a throw-away data folder, and plays the scenario of tests/ko/kotest.koplugin.
#
#   sh tests/ko/run.sh [work_folder]
#
# Credentials come from .env and are only written to the throw-away folder
# (mode 600), removed at the end. No write is ever sent to the server.
#
# KOTEST_LANG=ja sh tests/ko/run.sh   runs the scenario with KOReader set to that language.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${1:-/tmp/grimmory-kotest}"
HOME_T="$WORK/kohome"
OUT="$WORK/out"

rm -rf "$WORK"
mkdir -p -m 700 "$WORK" "$HOME_T/plugins" "$HOME_T/settings" "$HOME_T/books" "$OUT"

cp -r "$ROOT/grimmory-ink.koplugin" "$HOME_T/plugins/"
cp -r "$ROOT/tests/ko/kotest.koplugin" "$HOME_T/plugins/"

python3 -I - "$ROOT/.env" "$HOME_T" "${KOTEST_LANG:-}" <<'EOF'
import sys
env = {}
for line in open(sys.argv[1]):
    line = line.strip()
    if line and not line.startswith("#") and "=" in line:
        k, v = line.split("=", 1)
        env[k] = v.strip().strip('"').strip("'")
home = sys.argv[2]
lang = sys.argv[3]
def lua(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'
with open(home + "/settings/grimmory_ink.lua", "w") as f:
    f.write("return {\n")
    f.write('    ["base_url"] = %s,\n' % lua(env["GRIMMORY_URL"]))
    f.write('    ["username"] = %s,\n' % lua(env["GRIMMORY_USER"]))
    f.write('    ["password"] = %s,\n' % lua(env["GRIMMORY_PASS"]))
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
EOF
chmod 600 "$HOME_T/settings/grimmory_ink.lua"

export KO_HOME="$HOME_T"
export KOTEST_OUT="$OUT"
export EMULATE_READER_W="${KOTEST_W:-1072}" EMULATE_READER_H="${KOTEST_H:-1448}" EMULATE_READER_DPI="${KOTEST_DPI:-300}"
export LC_ALL=en_US.UTF-8

# Virtual screen: nothing shows up on your desktop.
timeout "${KOTEST_TIMEOUT:-170}" xvfb-run -a -s "-screen 0 1280x1600x24" \
    env -u WAYLAND_DISPLAY SDL_VIDEODRIVER=x11 /usr/bin/koreader > "$OUT/koreader.out" 2>&1 || echo "koreader exited with code $?" >> "$OUT/koreader.out"

echo "== scenario log"
cat "$OUT/kotest.log" 2>/dev/null || echo "(no log)"
echo "== screenshots"
ls "$OUT"/*.png 2>/dev/null | sed 's#.*/##' || true
echo "== end"
cat "$OUT/DONE" 2>/dev/null || echo "(scenario not finished)"
# The credentials must not outlive the test.
rm -f "$HOME_T/settings/grimmory_ink.lua"
