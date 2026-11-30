# UI-S05: shared phone lock for the device scripts. Source it from bash or zsh; do not run it.
#
# The lock is the directory /tmp/bokki-device-<UDID>.lock taken with mkdir (docs/engineering-rules.md §2-5,
# same path and BOKKI_DEVICE_LOCK override as devicectl_night_ip11.py and lite_w0_measure.py). A lock held by
# someone else is never removed: the script stops with a message instead. Only the lock this script created is
# released. A script started by a script that already holds the same lock (devicectl_verify_ip11.sh runs
# devicectl_soak.sh) sees BOKKI_DEVICE_LOCK_HELD and runs under the parent's lock.
#
# Use at the top level of the script, not inside a function (zsh runs a function's EXIT trap when the function
# returns):
#   . "<Scripts>/device_lock.sh"
#   device_lock_acquire "$UDID" || exit 1
#   trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM

device_lock_path=""
device_lock_owned=0

device_lock_acquire() {
    device_lock_path="${BOKKI_DEVICE_LOCK:-/tmp/bokki-device-$1.lock}"
    if [ -n "${BOKKI_DEVICE_LOCK_HELD:-}" ] && [ "$BOKKI_DEVICE_LOCK_HELD" = "$device_lock_path" ] \
        && [ -d "$device_lock_path" ]; then
        echo "device lock $device_lock_path is held by the calling script; running under it" >&2
        return 0
    fi
    if ! mkdir "$device_lock_path" 2>/dev/null; then
        echo "FAIL: another session is using this phone (lock $device_lock_path exists). Nothing was run." >&2
        echo "      The lock is not removed here; wait for that run to end, or ask before removing it." >&2
        return 1
    fi
    device_lock_owned=1
    BOKKI_DEVICE_LOCK_HELD="$device_lock_path"
    export BOKKI_DEVICE_LOCK_HELD
    echo "device lock taken: $device_lock_path" >&2
}

device_lock_release() {
    if [ "$device_lock_owned" = 1 ]; then
        rmdir "$device_lock_path" 2>/dev/null || echo "warning: could not remove $device_lock_path" >&2
        device_lock_owned=0
        echo "device lock released: $device_lock_path" >&2
    fi
}
