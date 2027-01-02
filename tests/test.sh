#!/bin/bash
# Installs, runs, and purges the real package with a faked GitHub. Only run this as root on a disposable machine.
set -eo pipefail
cd "$(dirname "$0")/.."
package="$(ls "$PWD"/github-cron_*_all.deb)"
work="$(mktemp -d)"
export DEBIAN_FRONTEND=noninteractive FAKE="$work" PATH="$work/bin:$PATH"
trap 'dpkg --purge --force-depends github-cron > /dev/null 2>&1; rm -rf "$work"' EXIT

function check { if [ "$2" = "$3" ]; then echo "ok: $1"; else printf 'FAILED: %s\nexpected:\n%s\nactual:\n%s\n' "$1" "$3" "$2"; exit 1; fi; }
function run { : > "$work"/dispatched; echo "$1" > "$work"/now; github-cron 2> "$work"/stderr && status=0 || status=$?; sort -o "$work"/dispatched.sorted "$work"/dispatched; }
function count { grep -c "^$1 " "$work"/dispatched || true; }

mkdir "$work"/bin
cat > "$work"/bin/date <<'FAKE_DATE'
#!/bin/bash
if [ "$*" = +%s ]; then cat "$FAKE"/now; else exec /usr/bin/date "$@"; fi
FAKE_DATE
cat > "$work"/bin/sleep <<'FAKE_SLEEP'
#!/bin/bash
FAKE_SLEEP
cat > "$work"/bin/curl <<'FAKE_CURL'
#!/bin/bash
case "$*" in
  *metadata.google.internal*) echo '{"access_token":"gcp_fake"}'; exit ;;
  *secretmanager.googleapis.com/v1/projects/p/secrets/s/versions/latest:access*)
    grep -qxF 'Authorization: Bearer gcp_fake' && [ -e "$FAKE"/secret ] || exit 22
    echo "{\"payload\":{\"data\":\"$(base64 -w 0 "$FAKE"/secret)\"}}"; exit ;;
esac
grep -qE '^Authorization: Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$' || exit 22
! [ -e "$FAKE"/offline ] || exit 6
case "$*" in
  */access_tokens) echo '{"token":"ghs_fake"}' ;;
  *) echo '[{"id":1,"suspended_at":null},{"id":2,"suspended_at":"2026-01-01T00:00:00Z"}]' ;;
esac
FAKE_CURL
cat > "$work"/bin/gh <<'FAKE_GH'
#!/bin/bash
[ "$GH_TOKEN" = ghs_fake ] && ! [ -e "$FAKE"/offline ] || exit 1
case "$*" in
  */installation/repositories*) cat "$FAKE"/repositories ;;
  *)
    repository="$(grep -oE 'repos/[^ ]+/dispatches' <<< "$*" | sed 's~repos/~~; s~/dispatches~~')"
    echo "try $repository" >> "$FAKE"/tried
    if grep -qxF "$repository" "$FAKE"/broken; then cat "$FAKE"/error >&2; exit 1; fi
    arguments="$*"
    echo "${arguments##*event_type=cron.} $repository" >> "$FAKE"/dispatched
    ;;
esac
FAKE_GH
chmod +x "$work"/bin/*
seq -f 'owner/repo.%g' 1 40 > "$work"/repositories
: > "$work"/broken
echo 'gh: Server Error (HTTP 500)' > "$work"/error

dpkg --install --force-depends "$package" > "$work"/log 2>&1 && status=0 || status=$?
check "install fails without configuration" "$status" 1
printf 'github-cron github-cron/github_app_id string 42\ngithub-cron github-cron/github_app_private_key string %s\n' "$work"/key.pem | debconf-set-selections
dpkg --configure --force-depends github-cron > "$work"/log 2>&1 && status=0 || status=$?
check "install fails if the private key does not exist" "$status" 1
echo garbage > "$work"/key.pem
dpkg --configure --force-depends github-cron > "$work"/log 2>&1 && status=0 || status=$?
check "install fails if the private key is invalid" "$status" 1
openssl genrsa -out "$work"/key.pem 2048 2> /dev/null
cp "$work"/key.pem "$work"/key.expected
dpkg --configure --force-depends github-cron > "$work"/log 2>&1 || { cat "$work"/log; exit 1; }
check "private key is copied" "$(cat /etc/github-cron/private-key.pem)" "$(cat "$work"/key.expected)"
check "secrets are only readable by root" "$(stat -c '%a %U:%G' /etc/github-cron /etc/github-cron/private-key.pem /etc/github-cron/github-cron.conf)" "$(printf '700 root:root\n400 root:root\n400 root:root')"
check "no telemetry is configured" "$(grep -c OTEL /etc/github-cron/github-cron.conf /usr/bin/github-cron | xargs)" "/etc/github-cron/github-cron.conf:0 /usr/bin/github-cron:0"
rm "$work"/key.pem
dpkg --install --force-depends "$package" > "$work"/log 2>&1 || { cat "$work"/log; exit 1; }
check "reinstall keeps the private key" "$(cat /etc/github-cron/private-key.pem)" "$(cat "$work"/key.expected)"

start="$(/usr/bin/date -u -d 2025-01-01T00:00:00Z +%s)"
run "$start"
check "first run succeeds" "$status" 0
check "first run dispatches hourly once per repository" "$(count hourly)" 40
run "$((start + 60))"
check "second run in the same hour dispatches nothing" "$(wc -l < "$work"/dispatched)" 0

for hour in $(seq 1 24); do run "$((start + hour * 3600))"; cat "$work"/dispatched; done > "$work"/day
check "every repository gets 24 hourly per day" "$(grep -c '^hourly ' "$work"/day)" 960
check "every repository gets exactly one daily per day" "$(grep '^daily ' "$work"/day | sort | uniq -c | awk '{ print $1 }' | sort | uniq -c | xargs)" "40 1"

echo $((start + 24 * 3600)) > /var/lib/github-cron/last_run
run "$((start + 366 * 24 * 3600))"
check "a year of downtime is caught up with one dispatch per interval" "$(cut -d ' ' -f 1 "$work"/dispatched | sort | uniq -c | xargs)" "40 daily 40 hourly 40 monthly 40 weekly 40 yearly"

echo "$((start + 28 * 24 * 3600 - 3600))" > /var/lib/github-cron/last_run
run "$((start + 31 * 24 * 3600 - 3600))"
check "no monthly on days 29 to 31" "$(count monthly)" 0

echo owner/repo.7 > "$work"/broken
now="$((start + 400 * 24 * 3600))"
echo "$((now - 3600))" > /var/lib/github-cron/last_run
run "$now"
check "a failed dispatch fails the run" "$status" 1
check "a failed dispatch is stored" "$(grep -c '^hourly owner/repo.7$' /var/lib/github-cron/queue)" 1
run "$((now + 3600))"
check "a failed dispatch is stored only once" "$(grep -c '^hourly owner/repo.7$' /var/lib/github-cron/queue)" 1
: > "$work"/broken
run "$((now + 7200))"
check "a stored dispatch is retried first" "$(head -n 1 "$work"/dispatched | cut -d ' ' -f 2)" owner/repo.7
check "a stored dispatch is not sent twice" "$(grep -c '^hourly owner/repo.7$' "$work"/dispatched)" 1
check "the queue is empty after a successful retry" "$(cat /var/lib/github-cron/queue)" ""

touch "$work"/offline
run "$((now + 10800))"
check "an outage stores everything" "$(grep -c '^hourly ' /var/lib/github-cron/queue)" 40
rm "$work"/offline
sed -i '/^owner\/repo.7$/d' "$work"/repositories
run "$((now + 14400))"
check "stored dispatches of inaccessible repositories are dropped" "$status $(count hourly) $(grep -c 'owner/repo.7$' "$work"/dispatched || true)" "0 39 0"

cp "$work"/repositories "$work"/broken
echo 'gh: You have exceeded a secondary rate limit (HTTP 403)' > "$work"/error
: > "$work"/tried
run "$((now + 18000))"
check "a rate limit stops further requests" "$(wc -l < "$work"/tried)" 1

: > "$work"/broken
seq -f 'owner/repo.%g' 1 40 > "$work"/repositories
echo 'github-cron github-cron/github_app_private_key string projects/p/secrets/s' | debconf-set-selections
dpkg --install --force-depends "$package" > "$work"/log 2>&1 && status=0 || status=$?
check "install fails if the secret cannot be read" "$status" 1
echo garbage > "$work"/secret
dpkg --configure --force-depends github-cron > "$work"/log 2>&1 && status=0 || status=$?
check "install fails if the secret is not a private key" "$status" 1
cp "$work"/key.expected "$work"/secret
dpkg --configure --force-depends github-cron > "$work"/log 2>&1 || { cat "$work"/log; exit 1; }
check "no private key is stored when using a secret" "$(ls /etc/github-cron)" github-cron.conf
rm /var/lib/github-cron/queue /var/lib/github-cron/last_run
run "$((now + 21600))"
check "dispatching works with a secret" "$status $(count hourly)" "0 40"
rm "$work"/secret
run "$((now + 25200))"
check "an unreadable secret stores everything" "$status $(grep -c '^hourly ' /var/lib/github-cron/queue)" "1 40"

dpkg --purge --force-depends github-cron > /dev/null 2>&1
check "purge removes all secrets and state" "$(ls -d /etc/github-cron /var/lib/github-cron 2> /dev/null)" ""
