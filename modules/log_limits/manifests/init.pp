# Stop syslog and the systemd journal filling the disk.
#
# Ubuntu rotates the system logs weekly whatever their size, and lets the
# journal grow to 4GB. A few weeks of out of memory reports came to 9GB.
#
# $syslog_max_size rotates a log early, at the next nightly logrotate run.
# $journal_max_use deletes the oldest journal entries to stay under the limit.
#
# Tests: modules/log_limits/test/run.sh
class log_limits (
  Pattern[/\A\d+[kMG]\z/] $syslog_max_size = '200M',
  Pattern[/\A\d+[KMG]\z/] $journal_max_use = '1G',
) {
  # logrotate rejects a second file naming the same logs, so the packaged one
  # has to be edited.
  file_line { 'rsyslog logrotate maxsize':
    path  => '/etc/logrotate.d/rsyslog',
    line  => "\tmaxsize ${syslog_max_size}",
    match => '^\s*maxsize\s',
    after => '^\s*weekly\s*$',
  }

  file { '/etc/systemd/journald.conf.d':
    ensure => directory,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
  }

  file { '/etc/systemd/journald.conf.d/size.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => "# Managed by puppet (log_limits).\n[Journal]\nSystemMaxUse=${journal_max_use}\n",
    notify  => Exec['restart systemd-journald for log_limits'],
  }

  exec { 'restart systemd-journald for log_limits':
    command     => 'systemctl restart systemd-journald',
    path        => ['/usr/bin', '/bin'],
    refreshonly => true,
  }
}
