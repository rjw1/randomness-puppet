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
include apache::mod::cgid
class { 'wiki_guard': bypass_addresses => ['127.0.0.9', '2001:db8::/64'] }
PP
# There is no systemd here, so managing the cleaner service is expected to fail.
bundle exec puppet apply --color=false --modulepath=modules:vendor/modules /tmp/test.pp 2>&1 |
  grep -E '^Error' | grep -v 'htcacheclean'
if [ ! -f /etc/apache2/wiki-guard.conf ]; then
  echo "FAIL: wiki_guard was not applied"
  exit 1
fi

runs=/tmp/runs
: > $runs && chmod 666 $runs
mkdir -p /srv/wiki/edit
cat > /srv/wiki/wiki.cgi <<'CGI'
#!/bin/sh
echo "$REQUEST_METHOD $REQUEST_URI" >> /tmp/runs
[ "$REQUEST_METHOD" = POST ] && cat > /dev/null
case "$QUERY_STRING" in
  Dies) kill -9 $$ ;;
  Setc) echo "Set-Cookie: a=b" ;;
  Missing) echo "Status: 404 Not Found" ;;
  Oops) echo "Status: 500 Internal Server Error" ;;
esac
echo "X-Seen-Cookie: [$HTTP_COOKIE]"
printf 'Content-Type: text/html\n\nrun %s\n' "$(wc -l < /tmp/runs)"
[ "$QUERY_STRING" = Big ] && head -c 2000000 /dev/urandom | base64
exit 0
CGI
chmod 755 /srv/wiki/wiki.cgi
cp /srv/wiki/wiki.cgi /srv/wiki/edit/
echo secret > /srv/wiki/wiki.conf
htpasswd -bc /etc/apache2/test.passwd editor pw 2>/dev/null
cat > /etc/apache2/conf.d/test.conf <<'VHOST'
Listen 8080
<VirtualHost *:8080>
  ServerName wiki.test
  DocumentRoot /srv/wiki
  AddHandler cgi-script .cgi
  DirectoryIndex wiki.cgi
  SetOutputFilter DEFLATE
  <Directory /srv/wiki>
    Options +ExecCGI
    AllowOverride All
    Require all granted
  </Directory>
  <Files wiki.conf>
    Require all denied
  </Files>
  <Location /edit/>
    AuthType Basic
    AuthName edit
    AuthUserFile /etc/apache2/test.passwd
    Require valid-user
  </Location>
  Include /etc/apache2/wiki-guard.conf
</VirtualHost>
VHOST
mkdir -p /var/run/apache2 /var/lock/apache2 /var/cache/apache2/mod_cache_disk
chown www-data /var/lock/apache2 /var/cache/apache2/mod_cache_disk
apache2ctl configtest || exit 1
apache2ctl start
sleep 1

base=http://127.0.0.1:8080
failed=0
passed=0

result() { # <ok?> <description>
  if [ "$1" = 0 ]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "FAIL: $2"
  fi
}

check() { # <status> <cgi runs> <path> [curl options...]
  local status=$1 want=$2 path=$3 before code ran
  shift 3
  before=$(wc -l < $runs)
  code=$(curl -s --path-as-is -m 20 -D /tmp/headers -o /tmp/body -w '%{http_code}' "$@" "$base$path")
  ran=$(($(wc -l < $runs) - before))
  [ "$code" = "$status" ] && [ "$ran" = "$want" ]
  result $? "$path $* : got $code with $ran runs, wanted $status with $want"
}

header() { grep -qiE "$1" /tmp/headers; result $? "expected header /$1/ on: $2"; }
body() { grep -qa "$1" /tmp/body; result $? "expected '$1' in body of: $2"; }
no_body() { ! grep -qa "$1" /tmp/body; result $? "unexpected '$1' in body of: $2"; }

passed_challenge=(-H 'Cookie: other=x; wiki_history=1')
home=(--interface 127.0.0.9)
editor=(-u editor:pw)

history=(
  '/wiki.cgi?id=A;version=2'
  '/wiki.cgi?diffversion=1&id=A&version=2'
  '/wiki.cgi?id=A&amp;version=3'
  '/?action=list_all_versions;id=A'
  '/wiki.cgi?action=list_all_versions;id=A;format=rss'
  '/wiki.cgi?action=show_backlinks;id=A'
  '/%77iki.cgi?id=B;version=2'
)
for page in "${history[@]}"; do
  check 403 0 "$page"
  body 'Show this page' "$page"
  header '^cache-control: no-store' "$page"
  header '^x-robots-tag: noindex' "$page"
  check 200 1 "$page" "${passed_challenge[@]}"
  check 200 0 "$page" "${passed_challenge[@]}"
  check 403 0 "$page"
  body 'Show this page' "$page (cached)"
  no_body '^run ' "$page (cached)"
  check 200 1 "$page" "${home[@]}"
  check 200 1 "$page" "${home[@]}"
done
check 403 0 '/wiki.cgi?id=A;version=2' -I

page="/wiki.cgi?id=A%27s,_X%2C;version=2"
check 303 0 "$page" -d go=1
header '^set-cookie: wiki_history=1;.*secure;.*httponly;.*samesite=lax' "$page POST"
grep -qiF "location: https://127.0.0.1:8080$page" /tmp/headers || grep -qiF "location: https://127.0.0.1$page" /tmp/headers
result $? "redirect does not preserve the URL: $(grep -i ^location /tmp/headers)"

# A visitor who clicks the button should still get cached pages afterwards.
page='/wiki.cgi?id=Clicked;version=2'
check 303 0 "$page" -d go=1
! grep -qi '^set-cookie: wiki_fresh' /tmp/headers
result $? "clicking the button must not set wiki_fresh"
# curl will not send Secure cookies over http, so replay them by hand.
clicked=$(sed -nE 's/^[Ss]et-[Cc]ookie: ([^;]*);.*/\1/p' /tmp/headers | paste -sd';' -)
check 200 1 "$page" -H "Cookie: $clicked"
check 200 0 "$page" -H "Cookie: $clicked"

check 403 0 /wiki.conf
no_body 'Show this page' /wiki.conf

for page in '/wiki.cgi?Foo' / '/wiki.cgi?id=Bar' '/wiki.cgi?action=index' '/wiki.cgi?Version_2' '/wiki.cgi?Big'; do
  check 200 1 "$page"
  check 200 0 "$page"
  header '^cache-control: .*max-age=0' "$page"
done

page='/wiki.cgi?Foo'
cached=$(curl -s "$base$page")
check 200 0 "$page" -H 'Accept-Encoding: gzip, deflate, br'
check 200 0 "$page" -H 'Accept-Encoding: deflate, gzip'
for skip in "-H|Cookie: wiki_fresh=1" "-H|Cookie: a=b; My%20Wiki_userprefs=x&y" "--interface|127.0.0.9"; do
  check 200 1 "$page" "${skip%%|*}" "${skip#*|}"
  check 200 0 "$page"
  body "^$cached\$" "$page after skipping with ${skip#*|}"
done

for page in '/wiki.cgi?action=rc' '/wiki.cgi?action=rc;format=rss' '/wiki.cgi?id=A;conversion=3' '/wiki.cgi?action=edit;id=A' '/wiki.cgi?Setc'; do
  check 200 1 "$page"
  check 200 1 "$page"
done
check 404 1 '/wiki.cgi?Missing'
check 404 1 '/wiki.cgi?Missing'
check 500 1 '/wiki.cgi?Dies'
check 500 1 '/wiki.cgi?Dies'
check 500 1 '/wiki.cgi?Oops'
body '^run ' "the wiki's own error page"
check 500 1 '/wiki.cgi?Oops'

# Cookies the wiki does not use, such as analytics, must not split the cache.
page='/wiki.cgi?Shared'
check 200 1 "$page" -H 'Cookie: _ga=1'
header '^x-seen-cookie: \[\]' "$page"
check 200 0 "$page" -H 'Cookie: _ga=2'
check 200 0 "$page" -H 'Cookie: _ga=3; wiki_history=1'
check 200 0 "$page"
page='/wiki.cgi?id=Shared;version=2'
check 200 1 "$page" -H 'Cookie: _ga=1; wiki_history=1'
check 200 0 "$page" -H 'Cookie: wiki_history=1; _ga=2'
# A preferences cookie whose name is encoded must not reach a cached page.
check 200 1 '/wiki.cgi?Encoded' -H 'Cookie: Wiki_userpref%73=x'
header '^x-seen-cookie: \[\]' 'encoded preferences cookie'
# Pages that are not cached still get all their cookies.
check 200 1 '/wiki.cgi?action=rc' -H 'Cookie: a=b; Wiki_last_rc_visit=x'
header '^x-seen-cookie: \[a=b; Wiki_last_rc_visit=x\]' 'action=rc'
check 200 1 '/edit/wiki.cgi?Foo' "${editor[@]}" -H 'Cookie: Wiki_userprefs=x'
header '^x-seen-cookie: \[Wiki_userprefs=x\]' '/edit/'

# Forms are never cached, even when the URL looks like history.
for page in '/wiki.cgi?action=edit;id=A;version=1' '/wiki.cgi?id=A&version=1&action=delete' '/wiki.cgi?action=moderate;id=A;version=1' '/wiki.cgi?%61ction=edit;id=A;version=1' '/wiki.cgi?action=index;action=edit'; do
  check 200 1 "$page" "${passed_challenge[@]}"
  check 200 1 "$page" "${passed_challenge[@]}"
done
check 200 1 '/wiki.cgi?action=display;id=A;version=9' "${passed_challenge[@]}"
check 200 0 '/wiki.cgi?action=display;id=A;version=9' "${passed_challenge[@]}"

for script in /edit/wiki.cgi //edit/wiki.cgi /%65dit/wiki.cgi; do
  check 401 0 "$script?Foo"
  check 401 0 "$script?id=A;version=2"
  check 200 1 "$script?Foo" "${editor[@]}"
  check 200 1 "$script?Foo" "${editor[@]}"
  check 200 1 "$script?id=A;version=2" "${editor[@]}"
  check 200 1 "$script?id=A;version=2" "${editor[@]}"
done

# Paths after the script name go to the page they were meant for, or nowhere.
redirects() { # <path> <wanted location path>
  check 301 0 "$1"
  local location
  location=$(sed -nE 's/^[Ll]ocation: ([^\r]*)\r?$/\1/p' /tmp/headers)
  [ "$location" = "https://127.0.0.1:8080$2" ] || [ "$location" = "https://127.0.0.1$2" ]
  result $? "$1 redirected to '$location', wanted $2"
}
redirects '/wiki.cgi/wiki.cgi?Foo' '/wiki.cgi?Foo'
redirects '//wiki.cgi/wiki.cgi?Foo' '/wiki.cgi?Foo'
redirects '/wiki.cgi/?Foo' '/wiki.cgi?Foo'
redirects '/wiki.cgi/scripts/wiki.cgi' '/wiki.cgi'
redirects '/wiki.cgi/scripts/%3C/span%3Ehttp://wiki.cgi?A%27s,_X%2C' '/wiki.cgi?A%27s,_X%2C'
redirects '/wiki.cgi/http%3C/span%3E:/%3Cbr%20/wiki.cgi?id=A;version=2' '/wiki.cgi?id=A;version=2'
redirects '/index.cgi/scripts/wiki.cgi?Foo' '/index.cgi?Foo'
check 301 0 '/wiki.cgi/wiki.cgi?Foo' -I
for page in '/wiki.cgi/scripts/page-name-suggestions.cgi?page=A' /wiki.cgi/scripts/%3Ca '/wiki.cgi/notwiki.cgi?Foo'; do
  check 404 0 "$page"
done
# A POST could be somebody's edit, so it still reaches the wiki.
check 200 1 '/wiki.cgi/wiki.cgi' -d Save=1
check 401 0 '/edit/wiki.cgi/wiki.cgi?Foo'
check 200 1 '/edit/wiki.cgi/wiki.cgi?Foo' "${editor[@]}"

for save in /wiki.cgi /edit/wiki.cgi '/edit/wiki.cgi?id=A;version=2'; do
  check 200 1 "$save" "${editor[@]}" -d Save=1
  header '^set-cookie: wiki_fresh=1; max-age=21600; path=/; secure; httponly; samesite=lax' "$save POST"
done

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
