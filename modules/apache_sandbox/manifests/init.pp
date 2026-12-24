# Punch holes in the systemd sandbox of the packaged apache2 unit.
#
# apache2 2.4.66 on Ubuntu ships a hardened unit with ProtectHome=read-only,
# so CGIs can no longer write under /home. OpenGuides writes its Lucy search
# index there, and the pubology admin CGIs regenerate pages in their docroot;
# without this both fail with "Read-only file system". A drop-in keeps the
# rest of the hardening and survives package upgrades. File ownership still
# decides what www-data can write inside these paths.
#
# memory_max caps apache and its CGIs together. If they go over it the kernel
# kills only processes inside the unit, rather than picking from the whole host.
class apache_sandbox (
  Array[Stdlib::Absolutepath] $writable_paths = [],
  Optional[Pattern[/\A\d+[KMG]\z/]] $memory_max = undef,
) {
  file { '/etc/systemd/system/apache2.service.d':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }

  file { '/etc/systemd/system/apache2.service.d/writable-paths.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => epp('apache_sandbox/writable-paths.conf.epp', { 'writable_paths' => $writable_paths }),
    before  => Class['apache::service'],
    notify  => Exec['apache_sandbox-systemctl-daemon-reload'],
  }

  file { '/etc/systemd/system/apache2.service.d/memory-limit.conf':
    ensure  => stdlib::ensure($memory_max =~ NotUndef, 'file'),
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => "# Managed by puppet (apache_sandbox).\n[Service]\nMemoryMax=${memory_max}\n",
    before  => Class['apache::service'],
    notify  => Exec['apache_sandbox-systemctl-daemon-reload'],
  }

  exec { 'apache_sandbox-systemctl-daemon-reload':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
    notify      => Class['apache::service'],
  }
}
