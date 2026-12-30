set -euo pipefail
trap 'echo "STOP line=$LINENO"' ERR
umask 077
IFS= read -r envelope
verified=$(printf '%s' "$envelope" | docker exec -i intercity-backend node -e "$(printf %s VERIFY_CODE | base64 -d)")
unset envelope
read -r branch sha owner run artifact <<<"$verified"
[[ "$branch" =~ ^(rehearse|stage|launch|report|stop)-[0-9]{2}$ && "$sha" =~ ^[0-9a-f]{40}$ && "$owner" =~ ^[0-9]+$ && "$run" =~ ^[0-9]+$ && "$artifact" =~ ^[0-9a-f]{64}$ ]]
action=${branch%-*}
[[ "$(cat /opt/intercity/current_commit)" == 50e4728150e4dc9460913f56da4936dab184f5e8 ]]
root=/opt/intercity/ny2027
dir=$root/$sha
if [[ "$action" == rehearse ]]; then mkdir -p -m 700 "$root" "$dir"; fi
cd "$dir"
mkdir "run-$run"
printf '%s %s\n' "$(date -u +%FT%TZ)" "$verified" > "run-$run/audit"
if [[ "$action" == rehearse ]]; then
  cat > "run-$run/archive.tgz"
  echo "$artifact  run-$run/archive.tgz" |sha256sum -c --quiet -
  if [[ -e digest ]]; then [[ "$(cat digest)" == "$artifact" ]]; else
    tar --no-same-owner -xzf "run-$run/archive.tgz"
    echo "$artifact" > digest
  fi
fi
[[ "$(cat digest)" == "$artifact" ]]
bash sidecar.sh "$action" "$sha" "$owner" "$run"
