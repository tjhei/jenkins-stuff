#!/bin/sh

usage() {
    printf 'Usage: %s [--dry-run] [--watch]\n' "${0##*/}"
    printf 'List all Docker containers, remove exited ones, and kill and remove containers running for more than 10 hours.\n'
    printf 'Use --watch to run immediately and repeat every 10 minutes.\n'
    printf 'Use --dry-run to preview the actions. Requires Docker and BusyBox or GNU date.\n'
}

dry_run=false
watch=false
for option in "$@"; do
    case "$option" in
        --dry-run) dry_run=true ;;
        --watch) watch=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

cleanup() (
    containers=$(docker container ls --all --no-trunc --format '{{.ID}}\t{{.Names}}\t{{.Status}}') || return 1
    printf 'CONTAINER ID\tNAME\tSTATUS\n'
    [ -n "$containers" ] || return 0
    printf '%s\n' "$containers"

    now=$(date +%s) || return 1
    cutoff=$((now - 10 * 60 * 60))
    tab=$(printf '\t')
    result=0

    while IFS="$tab" read -r id name _status_text; do
        if ! state=$(docker container inspect --format '{{.State.Status}} {{.State.StartedAt}}' "$id"); then
            result=1
            continue
        fi
        status=${state%% *}

        case "$status" in
            exited)
                action='rm'
                reason='exited'
                ;;
            running)
                # BusyBox date accepts UTC timestamps in YYYY-MM-DD HH:MM:SS form.
                started_at=${state#* }
                started_at=${started_at%Z}
                started_at=${started_at%%.*}
                if [ -z "$started_at" ] || ! started=$(date -u -d "${started_at%%T*} ${started_at#*T}" +%s); then
                    printf 'Could not parse the start time for %s (%s).\n' "$name" "$id" >&2
                    result=1
                    continue
                fi
                [ "$started" -lt "$cutoff" ] || continue
                action='kill'
                reason='running for more than 10 hours'
                ;;
            *) continue ;;
        esac

        if "$dry_run"; then
            printf 'Would run docker container %s %s (%s, %s)\n' "$action" "$id" "$name" "$reason"
            if [ "$action" = kill ]; then
                printf 'Would run docker container rm %s (%s, after kill)\n' "$id" "$name"
            fi
        else
            printf 'Running docker container %s %s (%s, %s)\n' "$action" "$id" "$name" "$reason"
            if docker container "$action" "$id"; then
                if [ "$action" = kill ]; then
                    printf 'Running docker container rm %s (%s, after kill)\n' "$id" "$name"
                    docker container rm "$id" || result=1
                fi
            else
                result=1
            fi
        fi
    done <<EOF
$containers
EOF

    return "$result"
)

if ! "$watch"; then
    cleanup
    exit "$?"
fi

while true; do
    cleanup || printf 'Cleanup encountered errors. Retrying in 10 minutes.\n' >&2
    sleep 600 || exit 1
done
