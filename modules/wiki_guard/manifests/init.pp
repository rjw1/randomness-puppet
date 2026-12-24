# Challenge crawlers on expensive OpenGuides pages, and cache wiki pages.
#
# Page history and backlinks need a click on a button before they are shown,
# which is remembered for 30 days. Those, normal pages and indexes are cached
# for 6 hours. Edit installs under /edit are never challenged or cached.
#
# URLs with a path after the script name, such as /wiki.cgi/scripts/wiki.cgi?A,
# are redirected to the real page, or get a 404 if they do not end in a wiki
# script.
#
# This only installs the config. Switch it on for a wiki by ending its SSL
# vhost's custom_fragment with: Include /etc/apache2/wiki-guard.conf
#
# $bypass_addresses skip both the challenge and the cache.
#
# To empty the cache, for example after removing something from a page:
#   sudo find /var/cache/apache2/mod_cache_disk -mindepth 1 -delete
#
# Tests: modules/wiki_guard/test/run.sh
class wiki_guard (
  Array[Stdlib::IP::Address] $bypass_addresses = [],
) {
  include apache
  include apache::mod::headers
  include apache::mod::rewrite

  class { 'apache::mod::cache':
    cache_lock   => 'On',
    cache_header => 'On',
  }

  # The default limit of 1MB is not far above the largest index page.
  class { 'apache::mod::cache_disk':
    cache_max_filesize => 5000000,
  }

  file { '/usr/local/share/wiki-guard':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }

  file { '/usr/local/share/wiki-guard/challenge.html':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0644',
    source => 'puppet:///modules/wiki_guard/challenge.html',
  }

  file { '/etc/apache2/wiki-guard.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => epp('wiki_guard/wiki-guard.conf.epp', {
        'not_bypassed' => $bypass_addresses.map |$address| { " && ! -R '${address}'" }.join,
    }),
    require => [Package['httpd'], File['/usr/local/share/wiki-guard/challenge.html']],
    notify  => Class['apache::service'],
  }

  service { 'apache-htcacheclean':
    ensure  => running,
    enable  => true,
    require => Package['httpd'],
  }
}
