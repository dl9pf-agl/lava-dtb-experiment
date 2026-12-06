#!/bin/sh
# diag-matrix.sh <files-folder>: run an UNMODIFIED Weston (the one in the folder) on two connected DRM outputs
# over a matrix of "output Virtual-1 is set ready late" cases, and print one result line per run.
#
# Why: one run per case (diag-stockweston.sh) can hide timing effects: the stray flip event arrives before or
# after the accounted flips depending on timing. Repeats and several delays show whether a fix holds in general.
#
# Matrix: shell {desktop, kiosk} x delay of Virtual-1 {1, 300, 1500, 5000 ms, never} x 3 repeats, 12 s each.
#   (kiosk-shell readies each output when it is created, desktop-shell when the background of that output commits;
#    the shim delay-ready.so postpones weston_output_set_ready() for Virtual-1 by the given time.)
#
# Flow, in the order it runs:
#   1. copy the weston files of the folder into /usr, stop agl-compositor and the homescreen units
#   2. for every combination: write weston.ini, start weston as root (LIBSEAT_BACKEND=builtin), wait 12 s, record
#      "alive" or "ABORT" (plus the assertion line), kill it
#   3. print RUN lines and a summary of aborts per shell and delay
# Information only: always exits 0 (LAVA runs the steps with set -e).
set +e
files=${1:?folder with usr}

# 1. files and stop the session
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket 2>/dev/null
systemctl reset-failed
cp -a "$files"/usr/. /usr/
mkdir -p /run/wtest && chmod 700 /run/wtest
echo "weston: $(wc -c < /usr/bin/weston) bytes; libweston: $(find /usr/lib -maxdepth 1 -name 'libweston-*.so.0.0.0' | tr '\n' ' ')"

# run_one <shell> <delay-ms> <rep>: one weston start; prints the RUN line
run_one() {
	sh_name=$1; delay=$2; rep=$3
	printf '[core]\nshell=%s\n\n[output]\nname=Virtual-1\nmode=1920x1080\n\n[output]\nname=Virtual-2\nmode=1920x1080\n' \
		"$sh_name" > /tmp/w.ini
	env XDG_RUNTIME_DIR=/run/wtest LIBSEAT_BACKEND=builtin LD_LIBRARY_PATH=/usr/lib/weston \
		LD_PRELOAD=/usr/lib/delay-ready.so DELAY_OUTPUT=Virtual-1 DELAY_MS="$delay" \
		weston --backend=drm -c /tmp/w.ini --socket=wtest --log=/tmp/w-run.log --logger-scopes=log,drm-backend > /tmp/w-run.out 2>&1 &
	pid=$!
	sleep 12
	if kill -0 "$pid" 2>/dev/null; then
		res=alive
	else
		res=ABORT
	fi
	kill "$pid" 2>/dev/null
	sleep 2
	kill -9 "$pid" 2>/dev/null
	sleep 1
	flips=$(grep -h -c 'flip processing completed' /tmp/w-run.log /tmp/w-run.out 2>/dev/null | sort -n | tail -n 1)
	ass=$(grep -h -o 'kms.c:[0-9]*: atomic_flip_handler: Assertion[^'"'"']*' /tmp/w-run.log /tmp/w-run.out 2>/dev/null | head -n 1)
	crtcs=$(grep -h -o '\[CRTC:[0-9]*\] flip processing completed' /tmp/w-run.log /tmp/w-run.out 2>/dev/null | sort | uniq -c | awk '{printf "%s=%s ", $2, $1}')
	echo "RUN shell=$sh_name delay=$delay rep=$rep $res flips=$flips per-crtc: $crtcs $ass" | tee -a /tmp/matrix.lines
}

# 2. the matrix
for sh_name in desktop kiosk; do
	for delay in 1 300 1500 5000 -1; do
		for rep in 1 2 3; do
			run_one "$sh_name" "$delay" "$rep"
		done
	done
done

# 3. summary
echo "----- summary (aborts of 3 per shell and delay) -----"
awk '/^RUN/ { k = $2 " " $3; n[k]++; if ($5 == "ABORT") a[k]++ } END { for (k in n) print k, a[k] + 0 "/" n[k] }' /tmp/matrix.lines | sort
echo "----- end of matrix -----"
