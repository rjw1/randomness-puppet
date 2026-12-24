# Nightly file backups with backup2l, and an optional push to another machine.
#
# Each full backup gets its own directory in $backup_dir, with the incremental
# backups based on it. After 80 of those, about eleven weeks, a new one is
# started. This is because backup2l renames archives when it removes an old full
# backup, so the off-site copy would end up with a mix of old and new ones.
#
# If a backup or the push fails, file-backup.service is left failed.
#
# To restore the latest version of some files into the current directory:
#   BACKUP_DIR=<directory of one full backup> \
#     backup2l -c /etc/file-backup/config -r <pattern>
# Add -t <archive number> before -r for an older version.
#
# With $remote_dir set, the backups are pushed to that directory on the same
# machine, and with the same key, as mysql_backup. Nothing is ever removed at
# the other end.
#
# Tests: modules/file_backup/test/run.sh
class file_backup (
  Pattern[/\A(\/[\w-][\w.-]*)+\z/] $backup_dir = '/var/backup/files',
  Array[Pattern[/\A\/[\w.\/-]+\z/], 1] $sources = [
    '/etc',
    '/home',
    '/root',
    '/usr/local',
    '/var/spool/cron/crontabs',
    '/var/www',
  ],
  # Matched against the whole path by find. Things that can be rebuilt.
  Array[Pattern[/\A[\w.*\/-]+\z/]] $skip = [
    '*.nobackup*',
    '*/.bundle/cache/*',
    '*/.cpanm/work/*',
    '*/randomness-puppet/.tmp/*',
    '*/randomness-puppet/vendor/*',
  ],
  Integer[1] $keep_full = 2,
  String[1] $on_calendar = '*-*-* 04:00:00',
  Optional[Pattern[/\A[\w-]+\z/]] $remote_dir = undef,
) {
  include mysql_backup

  if $remote_dir and !$mysql_backup::remote {
    fail('file_backup: remote_dir needs mysql_backup::remote to be set')
  }
  $remote = $remote_dir ? {
    undef   => undef,
    default => "${mysql_backup::remote}:${remote_dir}",
  }

  stdlib::ensure_packages(['backup2l'])

  file { '/etc/file-backup':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0700',
  }

  file { '/etc/file-backup/config':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    content => epp('file_backup/config.epp', {
        'backup_dir' => $backup_dir,
        'sources'    => $sources,
        'skip'       => $skip,
        'keep_full'  => $keep_full,
        'remote'     => $remote,
    }),
  }

  file { '/usr/local/sbin/file-backup':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
    source => 'puppet:///modules/file_backup/file-backup.sh',
  }

  file { '/etc/systemd/system/file-backup.service':
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0644',
    source => 'puppet:///modules/file_backup/file-backup.service',
    notify => Exec['file_backup-systemctl-daemon-reload'],
  }

  file { '/etc/systemd/system/file-backup.timer':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => epp('file_backup/file-backup.timer.epp', { 'on_calendar' => $on_calendar }),
    notify  => Exec['file_backup-systemctl-daemon-reload'],
  }

  exec { 'file_backup-systemctl-daemon-reload':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
  }

  service { 'file-backup.timer':
    ensure    => running,
    enable    => true,
    require   => [
      Class['mysql_backup'],
      Package['backup2l'],
      File['/usr/local/sbin/file-backup'],
      File['/etc/file-backup/config'],
      File['/etc/systemd/system/file-backup.service'],
      File['/etc/systemd/system/file-backup.timer'],
    ],
    subscribe => Exec['file_backup-systemctl-daemon-reload'],
  }

  # The package's own cron job, which uses /etc/backup2l.conf.
  file { '/etc/cron.daily/zz-backup2l':
    ensure  => absent,
    require => Package['backup2l'],
  }
}
