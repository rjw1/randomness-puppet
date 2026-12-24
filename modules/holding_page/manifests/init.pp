# Show a maintenance page on a site while holding.enable exists in its docroot.
#
# This only installs the config. Make it available to a site by adding this to
# its SSL vhost's custom_fragment, before any other rewrite rules or
# wiki-guard.conf: Include /etc/apache2/holding-page.conf
#
# Visitors get a 503 with the site's own holding.html, or a default page if it
# does not have one. $bypass_addresses still see the site.
#
# Tests: modules/holding_page/test/run.sh
class holding_page (
  Array[Stdlib::IP::Address] $bypass_addresses = [],
) {
  include apache
  include apache::mod::rewrite

  file { '/usr/local/share/holding-page':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }

  file { '/usr/local/share/holding-page/holding.html':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0644',
    source => 'puppet:///modules/holding_page/holding.html',
  }

  file { '/etc/apache2/holding-page.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => epp('holding_page/holding-page.conf.epp', {
        'bypass_addresses' => $bypass_addresses,
    }),
    require => [Package['httpd'], File['/usr/local/share/holding-page/holding.html']],
    notify  => Class['apache::service'],
  }
}
