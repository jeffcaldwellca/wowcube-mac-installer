#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Tests without a cube. Nothing here uses Bluetooth.
#   test/run.sh                                  options, damaged files, missing kit, and refused or broken transfers with a stand-in for Docker and the cube
#   test/run.sh <project> <app_name> <app.oct>   also sends app.oct to WowCube's simulator, which plays <project>/<app_name>
#                                                (needs the kit with its simulator set up, and Docker; about a minute)
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"; I="$here/cube-install"; kit="${WOWCUBE_KIT:-$here/wowcube-create}"
t="$(mktemp -d)"; bad=0; sim=''
stop_sim() {                               # only the simulator started below (the kit's stop.sh does not work with macOS's sed)
    [ -n "$sim" ] || return
    local pid; pid="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["pid"])' "$t/sim/run_info.json" 2>/dev/null)"
    [ -n "$pid" ] && { : > "$t/sim/stop_requested"; kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null; }
    wait $sim 2>/dev/null; sim=''
}
trap 'stop_sim; rm -rf "$t"' EXIT
trap 'exit 130' INT TERM ALRM
check() {                                  # check <name> <exit code> <text in the output> <command...>
    local name="$1" code="$2" text="$3" out r; shift 3
    out="$("$@" 2>&1 </dev/null)"; r=$?
    if [ $r = "$code" ] && [[ "$out" == *"$text"* ]]; then echo "ok    $name"; else echo "WRONG $name (exit $r, wanted $code)"; printf '%s\n' "$out" | tail -5; bad=1; fi
}

python3 -I - "$t" <<'P'
import struct, sys, zlib
b = bytearray(4096); b[:4] = bytes.fromhex("cc0000bb"); b[56:65] = b"Test pack"
struct.pack_into("<I", b, 52, len(b)); struct.pack_into("<I", b, 4, zlib.crc32(b[8:]))
open(sys.argv[1] + "/good.oct", "wb").write(b); open(sys.argv[1] + "/cut.oct", "wb").write(b[:-1]); open(sys.argv[1] + "/good.bin", "wb").write(b)
b[2000] ^= 1; open(sys.argv[1] + "/damaged.oct", "wb").write(b)
P
none=(--kit "$t/none")
check "no arguments"           1 "usage:" "$I"
check "help"                   0 "usage:" "$I" --help
check "unknown option"         1 "unknown option --firmware" "$I" --firmware "$t/good.oct"
check "bad address"            1 "not a Bluetooth address" "$I" "$t/good.oct" --cube 12:34
check "option without a value" 1 "needs a value" "$I" "$t/good.oct" --cube
check "two apps"               1 "one app at a time" "$I" "$t/good.oct" "$t/good.oct"
check "missing file"           1 "no such file" "$I" "$t/no.oct" "${none[@]}"
check "damaged file"           1 "nothing was sent" "$I" "$t/damaged.oct" "${none[@]}"
check "incomplete file"        1 "nothing was sent" "$I" "$t/cut.oct" "${none[@]}"
check "not an .oct"            1 "nothing was sent" "$I" "$t/good.bin" "${none[@]}"
check "good file, no kit"      1 "git clone" "$I" "$t/good.oct" "${none[@]}"
ln -s "$I" "$t/link"
check "started through a link" 1 "nothing was sent" "$t/link" "$t/damaged.oct"

# Transfers without a cube and without Docker: a kit with an empty uploader, a `docker` that only writes what the uploader would, and something that answers in place of the cube.
# A copy of the project is tested, so that a real transfer that is running is not disturbed.
mkdir -p "$t/copy" "$t/bin" "$t/kit/simulator/dist/1.0/linux" "$t/wowcube-sim-linux"; cp -R "$here/cube-install" "$here/src" "$t/copy/"; F="$t/copy/cube-install"
: > "$t/wowcube-sim-linux/spptest"; tar czf "$t/kit/simulator/dist/1.0/linux/wowcube-sim-linux.tar.gz" -C "$t" wowcube-sim-linux
echo "linux=$(shasum -a 256 "$t/kit/simulator/dist/1.0/linux/wowcube-sim-linux.tar.gz" | cut -d' ' -f1) 1 x" > "$t/kit/simulator/dist/1.0/manifest.txt"
cat > "$t/bin/docker" <<'D'
#!/usr/bin/env bash
# the n-th `docker run` does what the n-th word of $PLAN says
[ "$1" = rm ] && kill "$(cat "$PLAN_AT.pid")" 2>/dev/null
[ "$1" = run ] || exit 0
echo $$ > "$PLAN_AT.pid"
echo run >> "$PLAN_AT"; what="$(echo "$PLAN" | cut -d' ' -f"$(grep -c . "$PLAN_AT")")"
echo "[mgr] Upload started: name='app.oct' type=7 sz=4096 chunk:0 segs:143"; echo "[mgr] TxnState: 10 -> 20 (chunk:0 emit:0/143)"
case "$what" in
    good) echo "[mgr] TxnState: 30 -> 40 (chunk:0 emit:143/143)"; echo "[mgr] Upload complete: 4096 bytes in 0.10s (40.0 KB/s)";;
    refused) echo "[mgr] TxnState: 20 -> 0 (chunk:0 emit:0/143)"; echo "[mgr] Upload interrupted: result=-2045 step=20";;
    asleep) echo "[mgr] TxnState: 30 -> 40 (chunk:0 emit:143/143)"; port="$(printf '%s\n' "$@" | sed -n 's/^BRIDGE_PORT=//p')"; exec 3<>"/dev/tcp/127.0.0.1/$port"; printf %s "$BRIDGE_TOKEN" >&3; sleep 1; kill "$(cat "$STAND_IN")"; exec sleep 40;;
    broken) echo "[mgr] TxnState: 30 -> 40 (chunk:0 emit:143/143)"; echo "[mgr] Upload interrupted: result=-2045 step=40";;
esac
D
chmod +x "$t/bin/docker"
python3 -I -c '
import socket, sys
s = socket.create_server(("127.0.0.1", 0)); open(sys.argv[1], "w").write(str(s.getsockname()[1])); kept = []
while True: kept.append(s.accept())' "$t/port" & cube=$!
for _ in $(seq 1 50); do [ -s "$t/port" ] && break; sleep 0.1; done
transfer() {                               # transfer <name> <exit code> <text> <how many tries> <plan>
    : > "$t/tries"; check "$1" "$2" "$3" env PATH="$t/bin:$PATH" PLAN="$5" PLAN_AT="$t/tries" WAIT_AGAIN=0 "$F" "$t/good.oct" --kit "$t/kit" --tcp "127.0.0.1:$(cat "$t/port")"
    local n; n="$(grep -c . "$t/tries")"; [ "$n" = "$4" ] || { echo "WRONG $1: tried $n times, wanted $4"; bad=1; }
}
transfer "a good transfer"                       0 "INSTALLED" 1 "good"
transfer "refused once: tried again"             0 "INSTALLED" 2 "refused good"
transfer "refused every time: gives up"          2 "The cube refused" 3 "refused refused refused good"
transfer "refused: says what the cube may be doing" 0 "optimizing its storage" 2 "refused good"
transfer "broken off half way: not tried again"  2 "not installed" 1 "broken good"
cat > "$t/token.py" <<'P'
import os, socket, subprocess, sys
s = socket.create_server(("127.0.0.1", 0)); T = "0123456789abcdef" * 2
b = subprocess.Popen([sys.argv[1], "--tcp", "127.0.0.1:%d" % s.getsockname()[1]], stdout=subprocess.PIPE, text=True, env={**os.environ, "BRIDGE_TOKEN": T}); cube, _ = s.accept(); cube.settimeout(5)
port = int(b.stdout.readline().split()[1])
def say(x): c = socket.create_connection(("127.0.0.1", port), timeout=5); c.sendall(x); return c
def shut(c):
    try: return c.recv(1) == b""
    except ConnectionResetError: return True
ok = shut(say(b"f" * 32 + b"evil")); c = say(T.encode() + b"hello"); ok = ok and cube.recv(99) == b"hello"; cube.sendall(b"hi"); ok = ok and c.recv(99) == b"hi"; b.kill(); print("token fine" if ok else "token wrong")
P
check "only our own program may use the bridge"  0 "token fine" python3 -I "$t/token.py" "$t/copy/build/cubebridge"
check "the bridge wants a token"                 2 "BRIDGE_TOKEN" env -u BRIDGE_TOKEN "$t/copy/build/cubebridge" --tcp "127.0.0.1:$(cat "$t/port")"
mkdir "$t/trap"; echo 'print("planted code ran")' | tee "$t/trap/struct.py" "$t/trap/zlib.py" > /dev/null; trapped() { (cd "$t/trap" && "$I" "$t/good.oct" "${none[@]}") | grep -c planted; }
check "a planted python file is not run"         1 "0" trapped
echo $cube > "$t/cube.pid"; before=$SECONDS
STAND_IN="$t/cube.pid" transfer "the cube goes away: does not wait for ever" 2 "not installed" 1 "asleep"
[ $((SECONDS - before)) -lt 20 ] || { echo "WRONG waited $((SECONDS - before)) s for a cube that was gone"; bad=1; }
wait $cube 2>/dev/null

if [ $# = 3 ]; then
    app="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")"; at=127.0.0.1:5362
    check "no simulated cube"  3 "no connection to the cube" "$I" "$app" --kit "$kit" --tcp $at
    (cd "$1" && WOWCUBE_BT_IMITATION=1 exec bash "$kit/tools/sim/run_hidden.sh" "$2" --seconds 75 --every-ms 5000 --allow-drops --allow-early-stop --no-keepalive --out-dir "$t/sim") > "$t/sim.log" 2>&1 & sim=$!
    for _ in $(seq 1 60); do lsof -nP -iTCP:5362 -sTCP:LISTEN >/dev/null 2>&1 && break; kill -0 $sim 2>/dev/null || { echo "WRONG the simulator did not start:"; tail -3 "$t/sim.log"; exit 1; }; sleep 0.5; done; sleep 3
    check "app sent to the simulated cube" 0 "INSTALLED" "$I" "$app" --kit "$kit" --tcp $at
    stop_sim
    python3 -I - "$app" "$t/sim" <<'P' || bad=1
import glob, sys
b = open(sys.argv[1], "rb").read(); f = glob.glob(sys.argv[2] + "/work/*.raw")
n = sum(b in open(x, "rb").read() for x in f)
print(("ok   " if n == 8 else "WRONG"), f"whole file stored on {n} of 8 modules"); sys.exit(n != 8)
P
fi
if [ $bad = 0 ]; then echo "all fine"; else echo "something is wrong"; exit 1; fi
