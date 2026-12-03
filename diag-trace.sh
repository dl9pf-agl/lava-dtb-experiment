#!/bin/sh
# diag-trace.sh: restart the session with the kernel's DRM trace events on and print which CRTC gets
# which vblank/flip event, delivered to which process, around the first assertion of the compositor.
#
# Why: the kernel's debug log showed one atomic commit that touches both CRTCs but not which
# CRTCs receive a flip-complete event. The drm tracepoints drm_vblank_event_queued/_delivered tell it.
#
# Flow, in the order it runs:
#   1. make sure tracefs is mounted and the drm trace events exist (print what is there)
#   2. restart the session (compositor first, applications after 5 s) with the trace on
#   3. stop the trace and print the event lines from 1 s before to 0.2 s after the first assertion
# Information only: the test never fails because of what it finds.
set +e
tr=/sys/kernel/tracing
[ -d $tr/events ] || mount -t tracefs nodev $tr 2>/dev/null
[ -d $tr/events ] || tr=/sys/kernel/debug/tracing
[ -d $tr/events ] || mount -t debugfs nodev /sys/kernel/debug 2>/dev/null
echo "tracefs at $tr"; ls $tr/events/drm 2>&1 | head -30
if [ ! -d $tr/events/drm ]; then echo "no drm trace events on this kernel"; exit 0; fi

systemctl stop homescreen.service launcher.service agl-compositor.service
systemctl reset-failed
echo 0 > $tr/tracing_on; echo > $tr/trace
echo 1 > $tr/events/drm/enable
echo 1 > $tr/tracing_on
t0=$(cut -d' ' -f1 /proc/uptime)
echo "uptime at start: $t0"
systemctl start agl-compositor.service
sleep 5
systemctl start homescreen.service launcher.service
sleep 6
echo 0 > $tr/tracing_on
journalctl -b --no-pager -o short-monotonic | grep 'agl-compositor\[' > /tmp/comp.log
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket

t_assert=$(awk -v t0="$t0" 'match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0; if (t >= t0 && /Assertion/) { print t; exit } }' /tmp/comp.log)
echo "first assertion at uptime ${t_assert:-none}; trace lines: $(wc -l < $tr/trace)"
grep -v '^#' $tr/trace | grep -E 'drm_vblank_event|drm_flip|drm_crtc' > /tmp/drmtrace.log
echo "event lines: $(wc -l < /tmp/drmtrace.log)"
# trace lines look like:  comm-pid [cpu] flags timestamp: event: fields   (timestamp = uptime in seconds)
if [ -n "$t_assert" ]; then
	echo "----- drm events from 1 s before to 0.2 s after the assertion -----"
	awk -v ta="$t_assert" '{ for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+\.[0-9]+:$/) { t = $i + 0; break } if (t >= ta - 1 && t <= ta + 0.2) print }' /tmp/drmtrace.log | cut -c1-200 | tail -n 120
else
	tail -n 60 /tmp/drmtrace.log | cut -c1-200
fi
echo 0 > $tr/events/drm/enable
echo "----- end of trace diagnosis -----"
