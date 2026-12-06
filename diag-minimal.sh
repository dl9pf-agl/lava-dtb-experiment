#!/bin/sh
# diag-minimal.sh <files-folder>: run the MINIMAL reproducer for the libweston DRM backend assertion, exactly as a
# Weston developer would on a machine with two connected outputs:
#
#     LD_PRELOAD=/usr/lib/delay-ready.so weston --backend=drm
#
# (no weston.ini, no output names, no shell option). The helper delay-ready.so marks the first output ready at once
# and every later one 3 s late (DELAY_MS=-1: never). The script repeats each case 3 times, 15 s each, and prints
# "alive" or "ABORT" plus the assertion line with file and line number.
#
# Flow, in the order it runs:
#   1. copy the weston files of the folder into /usr, stop agl-compositor and the homescreen units
#   2. for DELAY_MS in default(3000) and -1: three starts of weston; record alive/ABORT and the assertion line
#   3. print one RESULT line per run and a summary
# Information only: always exits 0 (LAVA runs the steps with set -e).
set +e
files=${1:?folder with usr}

# 1. files and stop the session
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket 2>/dev/null
systemctl reset-failed
cp -a "$files"/usr/. /usr/
mkdir -p /run/wtest && chmod 700 /run/wtest
echo "libweston files: $(find /usr/lib -maxdepth 1 -name 'libweston-*.so.0.0.0' | tr '\n' ' ')"
: > /tmp/minimal.lines

# run_one <label> <delay-ms or empty>: one start of weston
run_one() {
	label=$1; delay=$2
	if [ -n "$delay" ]; then
		env XDG_RUNTIME_DIR=/run/wtest LIBSEAT_BACKEND=builtin LD_LIBRARY_PATH=/usr/lib/weston \
			LD_PRELOAD=/usr/lib/delay-ready.so DELAY_MS="$delay" weston --backend=drm > /tmp/m.out 2>&1 &
	else
		env XDG_RUNTIME_DIR=/run/wtest LIBSEAT_BACKEND=builtin LD_LIBRARY_PATH=/usr/lib/weston \
			LD_PRELOAD=/usr/lib/delay-ready.so weston --backend=drm > /tmp/m.out 2>&1 &
	fi
	pid=$!
	sleep 15
	if kill -0 "$pid" 2>/dev/null; then res=alive; else res=ABORT; fi
	kill "$pid" 2>/dev/null; sleep 2; kill -9 "$pid" 2>/dev/null; sleep 1
	ass=$(grep -h -o 'kms.c:[0-9]*: atomic_flip_handler: Assertion[^'"'"']*' /tmp/m.out | head -n 1)
	order=$(grep -h 'delay-ready:' /tmp/m.out | tr '\n' ';' | cut -c1-150)
	echo "RESULT $label $res $ass | $order" | tee -a /tmp/minimal.lines
	# an abort without the known assertion is something else: show the end of weston's output once
	if [ "$res" = ABORT ] && [ -z "$ass" ] && [ ! -e /tmp/shown ]; then
		touch /tmp/shown
		echo "----- weston output (last 25 lines) of an abort without the assertion -----"
		tail -n 25 /tmp/m.out | cut -c1-200
		echo "-----"
	fi
}

# 2. the cases
for _ in 1 2 3; do run_one "delay=3000(default)" ""; done
for _ in 1 2 3; do run_one "delay=never" "-1"; done

# 3. summary
echo "----- summary -----"
awk '/^RESULT/ { k = $2; n[k]++; if ($3 == "ABORT") a[k]++ } END { for (k in n) print k, a[k] + 0 "/" n[k], "aborted" }' /tmp/minimal.lines
echo "----- end of minimal reproducer -----"
