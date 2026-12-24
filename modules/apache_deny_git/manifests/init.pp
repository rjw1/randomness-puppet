# Return 404 for .git paths on every apache vhost.
#
# Several docroots are git checkouts, so without this their full source and
# history can be downloaded. Set at server level rather than per vhost so that
# new vhosts are covered without having to remember it.
class apache_deny_git {
  apache::custom_config { 'deny-git':
    content => "# Managed by puppet (apache_deny_git).\nRedirectMatch 404 \"/\\.git\"\n",
  }
}
