#!/bin/sh
# diag-kdrm.sh: like diag-weston.sh, but with the kernel's DRM debug messages switched on for a few
# seconds around the crash, and the kernel lines around the first assertion printed afterwards.
#
# Why: the DRM backend scope of weston printed nothing, so the flip events and atomic commits are
# looked at from the kernel side (drm.debug: 0x01 core, 0x02 driver, 0x04 kms, 0x10 atomic, 0x20 vblank).
#
# Flow, in the order it runs:
#   1. restart the session as in diag-weston.sh (compositor first, applications after 5 s)
#   2. switch drm.debug on right before the applications start, off again 8 s later
#   3. find the first assertion in the compositor journal and print the kernel (dmesg) lines from
#      2 s before to 0.3 s after it, plus the compositor lines of the same window
# Everything is information only: the test never fails because of what it finds.
set +e
BITS=${KDEBUG:-0x37}

# 1. clean start
systemctl stop homescreen.service launcher.service agl-compositor.service
systemctl reset-failed
t0=$(cut -d' ' -f1 /proc/uptime)
echo "uptime at start: $t0, drm.debug bits $BITS"
systemctl start agl-compositor.service
sleep 5

# 2. debug on around the first frames of the applications
dmesg -C 2>/dev/null
echo "$BITS" > /sys/module/drm/parameters/debug
systemctl start homescreen.service launcher.service
sleep 8
echo 0 > /sys/module/drm/parameters/debug
sleep 1
dmesg > /tmp/kdrm.log
journalctl -b --no-pager -o short-monotonic | grep 'agl-compositor\[' > /tmp/comp.log
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket

# 3. the window around the first assertion after t0
t_assert=$(awk -v t0="$t0" 'match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0; if (t >= t0 && /Assertion/) { print t; exit } }' /tmp/comp.log)
echo "kernel log lines: $(wc -l < /tmp/kdrm.log)   first assertion at uptime ${t_assert:-none}"
echo "----- kernel log: first and last lines, and lines per second -----"
head -n 3 /tmp/kdrm.log | cut -c1-200
tail -n 3 /tmp/kdrm.log | cut -c1-200
awk 'match($0, /^\[ *[0-9.]+\]/) { t = int(substr($0, 2, RLENGTH - 2)); n[t]++ } END { for (t in n) print t, n[t] }' /tmp/kdrm.log | sort -n | tr '\n' ';'
echo
grep -c 'drm_atomic\|atomic' /tmp/kdrm.log
if [ -n "$t_assert" ]; then
	echo "----- kernel lines from 2 s before to 0.3 s after the assertion -----"
	awk -v ta="$t_assert" 'match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0; if (t >= ta - 2 && t <= ta + 0.3) print }' /tmp/kdrm.log | cut -c1-200 | tail -n 250
	echo "----- compositor lines of the same window -----"
	awk -v ta="$t_assert" 'match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0; if (t >= ta - 2 && t <= ta + 0.3) print }' /tmp/comp.log | grep -v -E 'wl_|xdg_|zxdg|agl_shell|weston_' | cut -c1-200 | tail -n 60
else
	echo "no assertion found; last kernel lines:"
	tail -n 60 /tmp/kdrm.log | cut -c1-200
fi
echo "----- end of kernel diagnosis -----"
