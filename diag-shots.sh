#!/bin/sh
# diag-shots.sh <files-folder>: swap the files of the folder into /usr, start the session the way the
# screenshooter test does (test picture on), take one screenshot per output and print each PNG as
# gzip + base64 between markers, so the picture can be recovered from the LAVA log.
#
# Why: the upload of screenshots (artiproxy, x0.at) does not work from the lab, but the pictures are
# needed to see what each of the two outputs shows when the reference sha1 does not match.
#
# Flow, in the order it runs:
#   1. copy "$files"/usr over /usr (as swap-weston.yaml does), stop the session
#   2. like agl-screenshot-test.sh: activate-by-default=false and hide-cursor in weston.ini,
#      HOMESCREEN_DEMO_CI=1 for the homescreen; start compositor, then homescreen; the launcher is
#      masked (runtime) and checked to be inactive
#   3. wait 40 s, run "agl-screenshooter -a" in /home/agl-driver
#   4. for each PNG print: name, sha1, size, then "BEGIN <name>", the base64 lines of the gzip, "END"
# Recover with: sed -n '/BEGIN name/,/END name/p' log | grep -v -e BEGIN -e END | base64 -d | gunzip > name
# Information only: always passes.
set +e
# the screenshooter finds the compositor socket of the agl-driver session here
export XDG_RUNTIME_DIR=/run/user/1001
files=${1:?folder with usr}

# 1. swap
systemctl stop homescreen.service launcher.service agl-compositor.service
systemctl reset-failed
cp -a "$files"/usr/. /usr/
ldconfig 2>/dev/null
md5sum /usr/lib/agl-compositor/libexec_compositor.so.0.0.24

# 2. same preparation as the screenshooter test
HS=homescreen
[ -f /usr/lib/systemd/system/flutter-ics-homescreen.service ] && HS=flutter-ics-homescreen
sed -i '/^\[core\]/a activate-by-default=false' /etc/xdg/weston/weston.ini
sed -i '/^\[core\]/a hide-cursor=true' /etc/xdg/weston/weston.ini
echo 'HOMESCREEN_DEMO_CI=1' > /etc/default/$HS
systemctl daemon-reload
systemctl start agl-compositor.service
sleep 5
systemctl start $HS.service
# the launcher stays off (stopped, and masked until reboot so nothing pulls it in)
systemctl mask --runtime --now launcher.service
systemctl is-active launcher.service
sleep 40
/usr/bin/agl-screenshooter -l

# 3. geometry: what the compositor was told about the outputs and what the screenshooter sees
echo "----- [output] sections of weston.ini -----"
awk '/^\[/ { p = ($0 == "[output]") } p' /etc/xdg/weston/weston.ini
echo "----- agl-screenshooter -l -----"
/usr/bin/agl-screenshooter -l 2>&1
echo "----- compositor log: outputs, positions, areas -----"
journalctl -b --no-pager -o cat | grep -E "Output '[^']*' enabled|Output HDMI|position view|Usable area|scale|transform|mode " | tail -n 20
echo "-----"

# 3b. screenshots
cd /home/agl-driver || exit 0
rm -f agl-screenshot-*.png
/usr/bin/agl-screenshooter -a 2>&1
ls -l agl-screenshot-*.png

# 4. print them
for f in agl-screenshot-*.png; do
	[ -f "$f" ] || continue
	echo "FILE $f sha1 $(sha1sum "$f" | cut -d' ' -f1) bytes $(wc -c < "$f") gz $(gzip -9 -c "$f" | wc -c)"
	echo "BEGIN $f"
	gzip -9 -c "$f" | base64
	echo "END $f"
done
