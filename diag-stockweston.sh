#!/bin/sh
# diag-stockweston.sh <files-folder>: run an UNMODIFIED Weston 15 (desktop-shell) on a machine with two
# connected DRM outputs, in three cases, and print what libweston logged.
#
# Why: the abort "atomic_flip_handler: Assertion output->atomic_complete_pending failed" was found with
# agl-compositor. This shows whether stock Weston hits it too when the shell marks the two outputs ready at
# different times, which is what a bug report to upstream Weston needs.
#
# Cases (each runs 20 s, then weston is killed):
#   A: no shim              both outputs get ready together (desktop-shell: when the background commits)
#   B: delay-ready.so       Virtual-1 is set ready 1500 ms after Virtual-2 (DELAY_OUTPUT/DELAY_MS)
#   C: delay-ready.so       Virtual-1 is never set ready (DELAY_MS=-1), like a curtain-only output
#
# Flow, in the order it runs:
#   1. copy the weston files of the folder into /usr, stop agl-compositor and the homescreen units
#   2. write a small weston.ini (desktop shell, both outputs 1920x1080) and a private runtime directory
#   3. for each case start weston as root (LIBSEAT_BACKEND=builtin), wait, report alive/dead and the log lines
#      about outputs, the shim, "DRM:" heads and assertions; then kill it
# Information only: always exits 0 (LAVA runs the steps with set -e).
set +e
files=${1:?folder with usr}

# 1. files and stop the session
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket 2>/dev/null
systemctl reset-failed
cp -a "$files"/usr/. /usr/
ls -l /usr/bin/weston /usr/lib/weston/desktop-shell.so /usr/lib/delay-ready.so
cat /sys/class/drm/card*-Virtual-*/status 2>/dev/null | tr '\n' ' '; echo

# 2. configuration and runtime directory
mkdir -p /run/wtest && chmod 700 /run/wtest
cat > /tmp/w.ini <<'INI'
[core]
shell=desktop

[output]
name=Virtual-1
mode=1920x1080

[output]
name=Virtual-2
mode=1920x1080
INI

# run_case <name> <env assignments...>: start weston with the given environment, wait, report, kill
run_case() {
	name=$1; shift
	echo "=== case $name"
	env XDG_RUNTIME_DIR=/run/wtest LIBSEAT_BACKEND=builtin LD_LIBRARY_PATH=/usr/lib/weston "$@" \
		weston --backend=drm -c /tmp/w.ini --socket=wtest --log=/tmp/w-"$name".log \
		--logger-scopes=log,drm-backend > /tmp/w-"$name".out 2>&1 &
	pid=$!
	sleep 20
	if kill -0 "$pid" 2>/dev/null; then
		echo "RESULT $name: weston still running after 20 s (pid $pid)"
	else
		wait "$pid"
		echo "RESULT $name: weston EXITED, status $?"
	fi
	grep -h -E "delay-ready|Output '|DRM: head|Assertion|atomic_flip_handler|Failed|failed|error" \
		/tmp/w-"$name".log /tmp/w-"$name".out 2>/dev/null | sort -u | cut -c1-200 | head -24
	echo "flips completed per CRTC (drm-backend scope): count, first and last time"
	grep -h 'flip processing completed' /tmp/w-"$name".log 2>/dev/null | awk '
		{ match($0, /CRTC:[0-9]+/); c = substr($0, RSTART, RLENGTH); n[c]++; last[c] = $1; if (!(c in first)) first[c] = $1 }
		END { for (c in n) print "    " c " " n[c] " first " first[c] " last " last[c] }'
	kill "$pid" 2>/dev/null
	sleep 3
	kill -9 "$pid" 2>/dev/null
	sleep 2
}

# 3. the cases
run_case A
run_case B LD_PRELOAD=/usr/lib/delay-ready.so DELAY_OUTPUT=Virtual-1 DELAY_MS=1500
run_case C LD_PRELOAD=/usr/lib/delay-ready.so DELAY_OUTPUT=Virtual-1 DELAY_MS=-1
echo "----- end of stock weston cases -----"
