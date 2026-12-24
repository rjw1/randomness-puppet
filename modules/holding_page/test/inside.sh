#!/bin/bash
# Runs inside the container started by run.sh.
set -uo pipefail

mkdir /work
tar -C /repo --exclude=vendor/bundle --exclude=.git --exclude=.bundle -cf - . | tar -C /work -xf -
cd /work
(bundle config set path /gems && bundle install --quiet --jobs 4) >/dev/null 2>&1 &
apt-get update -qq >/dev/null
wait

cat > /tmp/test.pp <<'PP'
class { 'apache':
  default_vhost  => false,
  purge_configs  => false,
  mpm_module     => 'worker',
  service_manage => false,
}
class { 'holding_page': bypass_addresses => ['127.0.0.9', '::1/128'] }
PP
bundle exec puppet apply --color=false --modulepath=modules:vendor/modules /tmp/test.pp 2>&1 | grep -E '^Error'
if [ ! -f /etc/apache2/holding-page.conf ]; then
  echo "FAIL: holding_page was not applied"
  exit 1
fi

mkdir -p /srv/own /srv/plain
echo 'site page' | tee /srv/own/index.html > /srv/plain/index.html
echo 'own holding page' > /srv/own/holding.html
cat > /etc/apache2/conf.d/test.conf <<'VHOST'
Listen 8080
<Directory /srv>
  Require all granted
</Directory>
<VirtualHost *:8080>
  ServerName own.test
  DocumentRoot /srv/own
  Include /etc/apache2/holding-page.conf
  Redirect /old http://example.com/
</VirtualHost>
<VirtualHost *:8080>
  ServerName plain.test
  DocumentRoot /srv/plain
  Include /etc/apache2/holding-page.conf
</VirtualHost>
VHOST
mkdir -p /var/run/apache2 /var/lock/apache2
apache2ctl configtest || exit 1
apache2ctl start
sleep 1

passed=0
failed=0
check() { # <status> <body> <site> <path> [curl options...]
  local status=$1 want=$2 site=$3 path=$4 code
  shift 4
  code=$(curl -sg -m 20 -o /tmp/body -w '%{http_code}' -H "Host: $site.test" "$@" "http://${server:-127.0.0.1}:8080$path")
  if [ "$code" = "$status" ] && grep -q "$want" /tmp/body; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "FAIL: $site$path $* : got $code, wanted $status with '$want'"
  fi
}

off() {
  check 200 'site page' own /
  check 200 'site page' plain /
  check 302 . own /old
  check 200 'own holding page' own /holding.html
  check 404 . plain /holding.html
}

off
touch /srv/own/holding.enable
check 503 'own holding page' own /
check 200 'site page' plain /
touch /srv/plain/holding.enable
for path in / /missing /old '/?a=b'; do
  check 503 'own holding page' own "$path"
  check 503 'Down for maintenance' plain "$path"
done
check 503 'own holding page' own / -d a=b
check 503 'Down for maintenance' plain / -d a=b
for site in own plain; do
  check 200 'site page' $site / --interface 127.0.0.9
  server='[::1]' check 200 'site page' $site /
done
rm /srv/*/holding.enable
off

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
