# Drop all traffic from listed addresses and networks.
#
# ufw stops at the first matching rule, so a deny has to come before the
# allows for public ports. ufw::deny appends, which leaves it with no effect
# once those allows exist, so rules are prepended here instead.
#
# Removing an address from the list does not remove its rule from the host.
# Do that by hand with: ufw delete deny from <address>
class ufw_blocklist (
  Array[Stdlib::IP::Address] $addresses = [],
) {
  include ufw

  $addresses.each |$address| {
    $pattern = regsubst($address, '\.', '\\.', 'G')

    exec { "ufw_blocklist-deny-${address}":
      command  => "ufw prepend deny from ${address}",
      unless   => "ufw status | grep -qE ' DENY +${pattern} *$'",
      path     => '/usr/sbin:/usr/bin:/sbin:/bin',
      provider => 'shell',
      require  => Class['ufw'],
    }
  }
}
