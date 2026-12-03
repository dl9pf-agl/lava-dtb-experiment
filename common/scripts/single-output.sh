#!/bin/sh
# single-output.sh [<output-name>]
#
# CI-only workaround: switch one display output off in weston.ini and restart the graphical session,
# so that the compositor runs with a single active output.
#
# Why: on the Raspberry Pi 4 with two HDMI outputs active, the compositor of Weston 15 (vimba and
# later) aborts in atomic_flip_handler (libweston/backend-drm/kms.c, "Assertion
# output->atomic_complete_pending failed") right after the homescreen shows its first frame, and
# systemd restarts it in a loop. Every graphical test then fails (for example the screenshooter).
# With one output the compositor is stable. The change is made at test time only: the image
# that ships is not touched. Remove the step from the job when Weston is fixed.
#
# Usage: single-output.sh [<output-name>]   (default HDMI-A-1: the homescreen runs on HDMI-A-2)
# Environment:
#   WESTON_INI            weston.ini to edit (default /etc/xdg/weston/weston.ini; for tests)
#   SINGLE_OUTPUT_FORCE   set to 1 to also run on boards that are not a Raspberry Pi 4
#
# Flow, in the order it runs:
#   1. only on a Raspberry Pi 4 (device-tree model), else say so and succeed
#   2. edit weston.ini: in the [output] section of <output-name> remove any mode= line and add
#      "mode=off"; add the section if there is none. Running it twice changes nothing more.
#   3. restart: stop the applications and the compositor, start the compositor, wait (up to 60 s)
#      until it reports ready to systemd, start the applications, wait 15 s
#   4. report to LAVA: single-output-<name>-off pass if the compositor is active and has not
#      asserted since the restart, else fail; the log shows the [output] sections and the evidence
# The script always exits 0 (LAVA runs the steps with set -e); the result is in the test case.
set +e

OUT=${1:-HDMI-A-1}
INI=${WESTON_INI:-/etc/xdg/weston/weston.ini}
CASE="single-output-$OUT-off"

# result <pass|fail>: report to LAVA when its helper exists, else only print
result() {
	echo "RESULT $CASE: $1"
	if command -v lava-test-case >/dev/null 2>&1; then
		lava-test-case "$CASE" --result "$1"
	fi
}

# 1. only on a Raspberry Pi 4
model=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null)
case "$model" in
	*"Raspberry Pi 4"*) ;;   # also matches "Raspberry Pi 400"
	*)
		if [ "${SINGLE_OUTPUT_FORCE:-0}" != 1 ]; then
			echo "SKIP: '$model' is not a Raspberry Pi 4, nothing to do"
			exit 0
		fi
		;;
esac

# 2. weston.ini: mode=off in the section of the output (awk rewrites the file in place)
[ -f "$INI" ] || { echo "ERROR: $INI is missing"; result fail; exit 0; }
tmp=$(mktemp)
awk -v out="$OUT" '
	# a section header ends the section being looked at
	/^\[/ { in_out = 0; section = $0 }
	# remember we are in an [output] section; the name= line tells which output it is
	section == "[output]" && $0 == "name=" out { in_out = 1; found = 1; print; print "mode=off"; next }
	# any other mode= line of the chosen output is replaced by the one above
	in_out && /^mode=/ { next }
	{ print }
	END { if (!found) printf "\n[output]\nname=%s\nmode=off\n", out }
' "$INI" > "$tmp"
cat "$tmp" > "$INI"
rm -f "$tmp"
echo "----- $INI [output] sections -----"
awk '/^\[/ { p = ($0 == "[output]") } p' "$INI"
echo "-----"

# 3. restart: the unit of the homescreen differs between images
HOMESCREEN=homescreen
[ -f /usr/lib/systemd/system/flutter-ics-homescreen.service ] && HOMESCREEN=flutter-ics-homescreen
APPS="$HOMESCREEN.service"
[ "$HOMESCREEN" = "homescreen" ] && APPS="$APPS launcher.service"

# shellcheck disable=SC2086  # APPS is a list of units
systemctl stop $APPS agl-compositor.service
systemctl reset-failed
asserts_before=$(journalctl -b --no-pager -o cat | grep -c "Assertion .output->atomic_complete_pending")
ready_before=$(journalctl -b --no-pager -o cat | grep -c "Sending ready to systemd")
systemctl start agl-compositor.service
i=0
while [ "$i" -lt 60 ]; do
	ready_now=$(journalctl -b --no-pager -o cat | grep -c "Sending ready to systemd")
	[ "$ready_now" -gt "$ready_before" ] && break
	i=$((i + 1))
	sleep 1
done
echo "compositor ready after ${i}s"
# shellcheck disable=SC2086
systemctl start $APPS
sleep 15

# 4. verdict: compositor active, no new assertion
asserts_now=$(journalctl -b --no-pager -o cat | grep -c "Assertion .output->atomic_complete_pending")
echo "assertions before: $asserts_before, now: $asserts_now"
journalctl -b --no-pager -o cat | grep -E "Output '[^']*' enabled|Added surface .* app_id" | tail -n 6
# shellcheck disable=SC2086
systemctl --no-pager is-active agl-compositor.service $APPS
if systemctl is-active --quiet agl-compositor.service && [ "$asserts_now" = "$asserts_before" ]; then
	result pass
else
	result fail
fi
exit 0
