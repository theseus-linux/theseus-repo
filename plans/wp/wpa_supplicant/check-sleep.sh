#!/bin/sh
# Run in the upstream build directory. Never attach to a real radio or bus.
set -eu
umask 077
tmp=$(mktemp -d /tmp/wpa-sleep.XXXXXXXX)
pid=
cleanup() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || :
        wait "$pid" || :
    fi
    rm -r -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Exercise the shipped helper with a short private socket path and this
# build's CLI. Fail before invoking it if either substitution stops matching.
sed -e "s|^dir=/run/wpa-supplicant-private$|dir=$tmp|" \
    -e 's|/usr/bin/wpa_cli |./wpa_cli |' \
    "$WORKDIR/wpa-supplicant-sleep" > "$tmp/notify"
grep -Fqx "dir=$tmp" "$tmp/notify"
grep -Fq './wpa_cli ' "$tmp/notify"
grep -Fqx 'ExecStart=/usr/bin/wpa_supplicant -u -g /run/wpa-supplicant-private/global' \
    "$WORKDIR/50-global-control.conf"
grep -Fqx 'RuntimeDirectoryMode=0700' "$WORKDIR/50-global-control.conf"
grep -Fqx 'ExecStartPre=-/usr/libexec/wpa-supplicant-sleep suspend' \
    "$WORKDIR/50-wpa-supplicant-sleep.conf"
grep -Fqx 'ExecStopPost=-/usr/libexec/wpa-supplicant-sleep resume' \
    "$WORKDIR/50-wpa-supplicant-sleep.conf"

# An absent provider is a no-op. Reject every unrelated command.
sh "$tmp/notify" suspend
sh "$tmp/notify" resume
if sh "$tmp/notify" terminate; then exit 1; fi

./wpa_supplicant -d -g "$tmp/global" > "$tmp/log" 2>&1 &
pid=$!
tries=0
until [ -S "$tmp/global" ]; do
    kill -0 "$pid" && [ "$tries" -lt 100 ] || { cat "$tmp/log"; exit 1; }
    tries=$((tries + 1))
    sleep 0.02
done
test "$(stat -c %a "$tmp/global")" = 700
for event in suspend resume suspend resume; do
    sh "$tmp/notify" "$event"
done
# The helper must reject an explicit FAIL even when wpa_cli exits zero.
# Its private copy resolves ./wpa_cli relative to the test directory.
printf '%s\n' '#!/bin/sh' 'echo FAIL' > "$tmp/wpa_cli"
chmod 700 "$tmp/wpa_cli"
if (cd "$tmp" && sh ./notify resume) 2>"$tmp/error"; then exit 1; fi
grep -Fq 'did not acknowledge resume' "$tmp/error"

# Bound a hung client. An outer deadline detects a missing inner timeout.
printf '%s\n' '#!/bin/sh' 'exec sleep 15' > "$tmp/wpa_cli"
rc=0
(cd "$tmp" && timeout -k 1s 5s sh ./notify suspend) 2>"$tmp/error" || rc=$?
test "$rc" = 1
grep -Fq 'did not acknowledge suspend' "$tmp/error"

kill "$pid"
wait "$pid"
pid=
test "$(grep -c 'System suspend notification' "$tmp/log")" = 2
test "$(grep -c 'System resume notification' "$tmp/log")" = 2
