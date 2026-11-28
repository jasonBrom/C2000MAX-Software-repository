# Sourced by the active transaction. Replace the stage and its file pointer together.
progress() {
    [ "${NR_JOB_PROGRESS:-}" = 1 ] || return 0
    printf '%s\n%s\n' "$1" "${2:-}" > /tmp/nradio-apk-manager/progress.new
    mv /tmp/nradio-apk-manager/progress.new /tmp/nradio-apk-manager/progress
}
transfer() {
    local target="$1" label="$2"
    shift 2
    : > /tmp/nradio-apk-manager/headers
    progress "$label" "$target"
    curl -fLsS --proto '=https' --proto-redir '=https' --connect-timeout 8 --retry 1 --retry-all-errors --retry-max-time 40 \
        -D /tmp/nradio-apk-manager/headers -o "$target" "$@"
}
