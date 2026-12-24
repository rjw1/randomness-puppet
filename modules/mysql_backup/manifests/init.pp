# Nightly MariaDB dumps, one file per database, with daily, weekly and monthly
# copies kept in $backup_dir and an optional push to another machine.
#
# Every database is dumped unless it is in $exclude, so new ones are picked up
# without changing anything here. The users and grants go in a separate file.
#
# If any dump or the push fails, mysql-backup.service is left failed. Old
# backups are only removed after a new one succeeds.
#
# To push, set $remote and $remote_host_key, then put the public key from
# /etc/mysql-backup/id_ed25519.pub in the remote user's authorized_keys as:
#   restrict,command="rrsync -wo -no-del <directory>" ssh-ed25519 ...
# They go in $remote_dir inside that directory, or straight into it if unset.
# Only the daily dumps are pushed and nothing is ever removed at the other end.
#
# Tests: modules/mysql_backup/test/run.sh
class mysql_backup (
  Stdlib::Absolutepath $backup_dir = '/var/backup/mysql',
  Array[Pattern[/\A[\w-]+\z/]] $exclude = ['information_schema', 'performance_schema', 'mysql', 'sys'],
  Integer[1] $keep_daily = 7,
  Integer[1] $keep_weekly = 5,
  Integer[1] $keep_monthly = 6,
  String[1] $on_calendar = '*-*-* 03:30:00',
  Optional[Pattern[/\A[\w-]+@[\w.-]+\z/]] $remote = undef,
  Optional[Pattern[/\Assh-ed25519 \S+\z/]] $remote_host_key = undef,
  Optional[Pattern[/\A[\w-]+\z/]] $remote_dir = undef,
) {
  if $remote and !$remote_host_key {
    fail('mysql_backup: remote_host_key is needed when remote is set')
  }

  file { '/etc/mysql-backup':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0700',
  }

  file { '/etc/mysql-backup/config':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    content => epp('mysql_backup/config.epp', {
        'backup_dir'   => $backup_dir,
        'exclude'      => $exclude,
        'keep_daily'   => $keep_daily,
        'keep_weekly'  => $keep_weekly,
        'keep_monthly' => $keep_monthly,
        'remote'       => $remote,
        'remote_dir'   => $remote_dir,
    }),
  }

  if $remote {
    $remote_host = $remote.split('@')[1]

    stdlib::ensure_packages(['rsync'])

    file { '/etc/mysql-backup/known_hosts':
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
      content => "${remote_host} ${remote_host_key}\n",
    }

    exec { 'mysql_backup-ssh-keygen':
      command => "ssh-keygen -q -t ed25519 -N '' -C mysql-backup@${facts['networking']['hostname']} -f /etc/mysql-backup/id_ed25519",
      creates => '/etc/mysql-backup/id_ed25519',
      path    => ['/usr/bin', '/bin'],
      require => File['/etc/mysql-backup'],
    }
  }

  file { '/usr/local/sbin/mysql-backup':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
    source => 'puppet:///modules/mysql_backup/mysql-backup.sh',
  }

  file { '/etc/systemd/system/mysql-backup.service':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0644',
    source => 'puppet:///modules/mysql_backup/mysql-backup.service',
    notify => Exec['mysql_backup-systemctl-daemon-reload'],
  }

  file { '/etc/systemd/system/mysql-backup.timer':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => epp('mysql_backup/mysql-backup.timer.epp', { 'on_calendar' => $on_calendar }),
    notify  => Exec['mysql_backup-systemctl-daemon-reload'],
  }

  exec { 'mysql_backup-systemctl-daemon-reload':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
  }

  service { 'mysql-backup.timer':
    ensure    => running,
    enable    => true,
    require   => [
      File['/usr/local/sbin/mysql-backup'],
      File['/etc/mysql-backup/config'],
      File['/etc/systemd/system/mysql-backup.service'],
      File['/etc/systemd/system/mysql-backup.timer'],
    ],
    subscribe => Exec['mysql_backup-systemctl-daemon-reload'],
  }

  # What this replaces. The old backups in /var/backup/databases are left alone.
  file { [
      '/etc/cron.daily/databases-automysqlbackup',
      '/usr/local/bin/automysqlbackup',
      '/usr/local/bin/automariadbbackup',
    ]:
      ensure => absent,
  }

  file { '/etc/automysqlbackup':
    ensure => absent,
    force  => true,
  }
}
