#!/bin/sh
# diag-weston.sh: restart agl-compositor with the drm-backend log scope on, start the applications,
# and print what the compositor logged just before its first assertion.
#
# Why: on the Raspberry Pi 4 the compositor aborts in atomic_flip_handler (kms.c:1944) a moment
# after the homescreen shows its first frame; the DRM backend's own log (page flips, commits per
# CRTC) shows which output the unexpected flip event belongs to.
#
# Flow, in the order it runs:
#   1. write a systemd drop-in that adds --logger-scopes=log,drm-backend to the compositor
#      arguments ("log" must be listed too: naming a scope replaces the default "log" scope)
#   2. stop the session, start the compositor, wait, start homescreen and launcher, wait
#   3. stop everything again so the crash loop does not flood the journal
#   4. print the compositor lines since step 2 and the 150 lines before the first assertion
# Output goes to the LAVA log. Nothing here makes the test fail: it only collects information.
set +e

# 1. the drop-in: take the arguments of the image's own drop-in and add the scopes
base=/usr/lib/systemd/system/agl-compositor.service.d/01-agl-compositor.conf
args=$(sed -n 's#^ExecStart=\(..*\)#\1#p' "$base" | tail -n 1)
mkdir -p /etc/systemd/system/agl-compositor.service.d
printf '[Service]\nExecStart=\nExecStart=%s --logger-scopes=log,drm-backend\n' "$args" \
	> /etc/systemd/system/agl-compositor.service.d/99-diag.conf
cat /etc/systemd/system/agl-compositor.service.d/99-diag.conf
systemctl daemon-reload

# 2. restart: remember the uptime so that only lines of this run are looked at
systemctl stop homescreen.service launcher.service agl-compositor.service
systemctl reset-failed
t0=$(cut -d' ' -f1 /proc/uptime)
echo "uptime at start: $t0"
systemctl start agl-compositor.service
sleep 5
systemctl start homescreen.service launcher.service
sleep 25

# 3. freeze: no more restarts
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket
sleep 2

# 4. the log of this run, compositor lines only, with monotonic timestamps
journalctl -b --no-pager -o short-monotonic | awk -v t0="$t0" '
	match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0; if (t >= t0 && /agl-compositor\[/) print }
' > /tmp/diag.log
echo "compositor lines since start: $(wc -l < /tmp/diag.log)"
echo "drm-backend scope lines:      $(grep -c -E '\[atomic\]|\[CRTC' /tmp/diag.log)"
echo "assertions:                   $(grep -c 'Assertion' /tmp/diag.log)"
first=$(grep -n 'Assertion' /tmp/diag.log | head -n 1 | cut -d: -f1)
echo "first assertion at line:      ${first:-none}"
if [ -n "$first" ]; then
	start=$((first - 150))
	[ "$start" -lt 1 ] && start=1
	echo "----- 150 lines before the first assertion -----"
	sed -n "${start},$((first + 3))p" /tmp/diag.log | cut -c1-230
else
	echo "----- last 80 lines -----"
	tail -n 80 /tmp/diag.log | cut -c1-230
fi
echo "----- end of diagnosis -----"
