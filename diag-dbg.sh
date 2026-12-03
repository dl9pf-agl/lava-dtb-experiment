#!/bin/sh
# diag-dbg.sh <files-folder>: copy the libweston of the DEBUG build over the one of the image, restart
# the session and print the "DBG" lines that the debug patch makes the DRM backend write, up to and
# around the first assertion.
#
# Why: the drm-backend log scope prints nothing on this target, so the debug patch uses weston_log().
# The lines show which outputs are in each atomic commit, which enabled outputs are left out, every
# flip event with the pending flag of its output, and the recovery state machine.
#
# Flow, in the order it runs:
#   1. copy the libraries from the given folder over /usr/lib (as swap-weston.yaml does)
#   2. restart the compositor, start homescreen and launcher after 5 s, wait 20 s, stop everything
#   3. print: the number of DBG lines, the recovery lines, the commits (first 40), and the lines from
#      the 60 DBG lines before the first assertion up to it
# Information only: nothing here makes the test fail.
set +e
files=${1:?folder with usr/lib}

# 1. swap the libraries
systemctl stop homescreen.service launcher.service agl-compositor.service
systemctl reset-failed
cp -a "$files"/usr/lib/. /usr/lib/
ldconfig 2>/dev/null
md5sum /usr/lib/libweston-15/drm-backend.so

# 2. restart; remember the uptime so that only this run's lines are looked at
t0=$(cut -d' ' -f1 /proc/uptime)
systemctl start agl-compositor.service
sleep 5
systemctl start homescreen.service launcher.service
sleep 20
systemctl stop homescreen.service launcher.service agl-compositor.service agl-compositor.socket
sleep 2
journalctl -b --no-pager -o short-monotonic | awk -v t0="$t0" 'match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0; if (t >= t0 && /agl-compositor\[/) print }' > /tmp/comp.log

# 3. what the debug prints say
grep 'DBG' /tmp/comp.log | sed -E 's/ [a-z0-9-]+ agl-compositor\[[0-9]+\]://' > /tmp/dbg.log
echo "DBG lines: $(wc -l < /tmp/dbg.log)   assertions: $(grep -c Assertion /tmp/comp.log)"
echo "----- recovery lines -----"
grep -E 'DBG (recovery|hotplug)' /tmp/dbg.log | head -n 30
echo "----- first 40 commits -----"
grep -E 'DBG commit' /tmp/dbg.log | head -n 40
echo "----- DBG lines and the assertion around the first assertion -----"
grep -E 'DBG|Assertion' /tmp/comp.log | sed -E 's/ [a-z0-9-]+ agl-compositor\[[0-9]+\]://' | awk '/Assertion/ { for (i = 0; i < n; i++) print buf[(start + i) % 60]; print; exit } { buf[(start + n) % 60] = $0; if (n < 60) n++; else start++ }' | cut -c1-220
echo "----- end of debug diagnosis -----"
