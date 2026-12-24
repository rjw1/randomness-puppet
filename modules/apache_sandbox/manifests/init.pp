# Punch holes in the systemd sandbox of the packaged apache2 unit.
#
# apache2 2.4.66 on Ubuntu ships a hardened unit with ProtectHome=read-only,
# so CGIs can no longer write under /home. OpenGuides writes its Lucy search
# index there, and the pubology admin CGIs regenerate pages in their docroot;
# without this both fail with "Read-only file system". A drop-in keeps the
# rest of the hardening and survives package upgrades. File ownership still
# decides what www-data can write inside these paths.
class apache_sandbox (
  Array[Stdlib::Absolutepath] $writable_paths = [],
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

  exec { 'apache_sandbox-systemctl-daemon-reload':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
    notify      => Class['apache::service'],
  }
}
