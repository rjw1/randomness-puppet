# Drop new incoming connections from whole networks.
#
# For lists too long to manage as individual ufw rules; use ufw_blocklist for
# single addresses. The rules live in their own nftables table, which is
# checked before ufw and survives ufw being reloaded.
#
# Each name in $lists is a file of networks in files/<name>.txt. Regenerate one
# with update.sh, as the networks an AS announces change over time.
class network_blocklist (
  Array[String[1]] $lists = [],
) {
  $networks = $lists.map |$list| {
    file("network_blocklist/${list}.txt").split("\n")
  }.flatten.filter |$network| { $network =~ Stdlib::IP::Address }

  stdlib::ensure_packages(['nftables'])

  file { '/etc/network-blocklist.nft':
    ensure       => file,
    owner        => 'root',
    group        => 'root',
    mode         => '0644',
    content      => epp('network_blocklist/network-blocklist.nft.epp', {
        'v4' => $networks.filter |$network| { $network =~ Stdlib::IP::Address::V4 },
        'v6' => $networks.filter |$network| { $network =~ Stdlib::IP::Address::V6 },
    }),
    validate_cmd => '/usr/sbin/nft -c -f %',
    require      => Package['nftables'],
    notify       => Service['network-blocklist'],
  }

  file { '/etc/systemd/system/network-blocklist.service':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0644',
    source => 'puppet:///modules/network_blocklist/network-blocklist.service',
    notify => Exec['network_blocklist-systemctl-daemon-reload'],
  }

  exec { 'network_blocklist-systemctl-daemon-reload':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
    notify      => Service['network-blocklist'],
  }

  service { 'network-blocklist':
    ensure  => running,
    enable  => true,
    restart => '/bin/systemctl reload-or-restart network-blocklist',
  }
}
