#!/bin/sh
# diag-combos.sh <files-folder|none> [default|launcher|quirk|all]: run the two-output agl-compositor/agl-screenshooter fixes through
# several combinations and print one result line per check.
#
# Why: the fixes (layout.c: curtain-only output set ready; screenshot.c: no offset) were tested with
# `agl-screenshooter -a`, launcher off, flutter quirk off. This covers the rest that can be set on the
# board: `-o <output>`, the launcher on, and the flutter-embedder quirk.
#
# Flow, in the order it runs:
#   1. swap the files of the folder into /usr (as swap-weston.yaml does); prepare the test picture
#      (as agl-screenshot-test.sh does); remember the number of old assertions in the journal
#   2. scenario "default": launcher off, quirk off: shots with -a, -o HDMI-A-1, -o HDMI-A-2
#   3. scenario "launcher": launcher on: shot with -a (picture not stable, only sizes and stability)
#   4. scenario "quirk": launcher off, [quirks] flutter-embedder-quirk=true: shot with -a
#   5. after every scenario print SCEN <name> compositor=<state> new_asserts=<n>
# Folder "none" skips the swap (the image's own files). The second argument runs one scenario only.
# Output lines: "SHOT <scenario> <args> <file> <w>x<h> <sha1>". Nothing here fails the job (set +e).
set +e
files=${1:?folder with usr, or "none"}
only=${2:-all}
export XDG_RUNTIME_DIR=/run/user/1001
INI=/etc/xdg/weston/weston.ini
HS=homescreen
[ -f /usr/lib/systemd/system/flutter-ics-homescreen.service ] && HS=flutter-ics-homescreen

# asserts: number of flip-event assertions in the journal of this boot
asserts() { journalctl -b --no-pager -o cat | grep -c "Assertion .output->atomic_complete_pending"; }

# session <launcher 0|1>: stop everything, start compositor, homescreen (and launcher), wait for it
session() {
	t0=$(cut -d' ' -f1 /proc/uptime)
	systemctl stop homescreen.service launcher.service flutter-ics-homescreen.service agl-compositor.service 2>/dev/null
	systemctl reset-failed
	systemctl start agl-compositor.service
	sleep 5
	systemctl start "$HS.service"
	[ "$1" = 1 ] && systemctl start launcher.service
	sleep 40
}

# shots <scenario> <args...>: run agl-screenshooter with the args, print size and sha1 of every picture
shots() {
	scen=$1; shift
	args="$*"
	cd /home/agl-driver || return
	rm -f agl-screenshot-*.png
	/usr/bin/agl-screenshooter "$@" 2>&1 | tail -n 3
	for f in agl-screenshot-*.png; do
		[ -f "$f" ] || continue
		# PNG header: width and height are big-endian 32 bit words at offset 16 and 20
		# shellcheck disable=SC2046  # the eight numbers must split into $1..$8
		set -- $(od -An -tu1 -j16 -N8 "$f")
		w=$(( $1 * 16777216 + $2 * 65536 + $3 * 256 + $4 ))
		h=$(( $5 * 16777216 + $6 * 65536 + $7 * 256 + $8 ))
		echo "SHOT $scen [$args] $f ${w}x${h} $(sha1sum "$f" | cut -d' ' -f1)"
	done
	[ -n "$(ls agl-screenshot-*.png 2>/dev/null)" ] || echo "SHOT $scen no picture written"
}

# result <scenario>: compositor state, new assertions since the swap, and the ready/assert lines of
# this scenario (uptime t0 is set by session)
result() {
	echo "SCEN $1 compositor=$(systemctl is-active agl-compositor.service) new_asserts=$(( $(asserts) - base ))"
	journalctl -b --no-pager -o short-monotonic | awk -v t0="$t0" '
		match($0, /^\[ *[0-9.]+\]/) { t = substr($0, 2, RLENGTH - 2) + 0 }
		t >= t0 && /agl-compositor\[/ && /set ready|ready to present|back curtain|Removed black|Flutter embedder|Assertion|initializing drm/ { print "J " $0 }
	' | cut -c1-170 | head -n 40
}

# 1. swap and prepare
systemctl stop homescreen.service launcher.service agl-compositor.service
[ "$files" = none ] || cp -a "$files"/usr/. /usr/
sed -i '/^\[core\]/a activate-by-default=false' "$INI"
sed -i '/^\[core\]/a hide-cursor=true' "$INI"
echo 'HOMESCREEN_DEMO_CI=1' > "/etc/default/$HS"
systemctl daemon-reload
base=$(asserts)
echo "baseline asserts (old boots): $base"

# 2. default
if [ "$only" = all ] || [ "$only" = default ]; then
systemctl mask --runtime launcher.service 2>/dev/null
session 0
shots default -a
shots default -o HDMI-A-1
shots default -o HDMI-A-2
result default
fi

# 3. launcher on
if [ "$only" = all ] || [ "$only" = launcher ]; then
systemctl unmask --runtime launcher.service 2>/dev/null
session 1
shots launcher -a
result launcher
fi

# 4. flutter quirk on
if [ "$only" = all ] || [ "$only" = quirk ]; then
systemctl mask --runtime launcher.service 2>/dev/null
if grep -q '^\[quirks\]' "$INI"; then
	sed -i '/^\[quirks\]/a flutter-embedder-quirk=true' "$INI"
else
	printf '\n[quirks]\nflutter-embedder-quirk=true\n' >> "$INI"
fi
grep -A2 '^\[quirks\]' "$INI"
session 0
shots quirk -a
result quirk
fi
echo "----- end of combinations -----"
