set -euo pipefail
timestamp=$(date -u +'%Y-%m-%dT%H:%M:%SZ')
failed=0
for service in backend postgres caddy identity routing; do
    if state=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "intercity-$service" 2>/dev/null); then
        case "$state" in
            'running '| 'running healthy') code=200 ;;
            'running starting') code=102 ;;
            *) code=503; failed=1 ;;
        esac
    else
        code=503
        failed=1
    fi
    printf '%s\t%s\t%s\t1\n' "$timestamp" "$code" "$service"
done
if available=$(df -Pk /opt/intercity 2>/dev/null | awk 'NR==2 && $4 ~ /^[0-9]+$/ {print $4}'); then
    if [[ "$available" =~ ^[0-9]+$ ]]; then
        code=200
        if (( available < 2097152 )); then code=507; failed=1; fi
        printf '%s\t%s\tdisk_free_kib\t%s\n' "$timestamp" "$code" "$available"
    else
        printf '%s\t503\tdisk_free_kib\t0\n' "$timestamp"
        failed=1
    fi
else
    printf '%s\t503\tdisk_free_kib\t0\n' "$timestamp"
    failed=1
fi

# The caller appends the checked SQL to this script as a quoted heredoc.
