# shellcheck shell=bash
# sys_pkg / sys_pkg_flush: apt-get packages for the admin role.

test_batches_missing_through_sudo() {
  fake_apt --installed rsync; role_file r <<<$'sys_pkg tree\nsys_pkg rsync\nsys_pkg sshfs'; run_install --role r
  assert_called '^sudo env DEBIAN_FRONTEND=noninteractive apt-get update$'
  assert_called '^apt-get install -y tree sshfs \(DEBIAN_FRONTEND=noninteractive\)$'
  [ "$(grep -c '^apt-get install' "$T/calls.log")" = 1 ] || fail "install not batched"
  assert_line 'apt tree: installed'; assert_line 'apt rsync: present'; assert_line 'apt sshfs: installed'
}
test_nothing_missing_never_calls_sudo() { fake_apt --installed tree; role_file r <<<'sys_pkg tree'; run_install --role r; assert_not_called '^(sudo|apt-get)'; assert_line 'apt tree: present'; }
test_off_path_binary_counts_via_dpkg()  { fake_apt --installed openssh-server; role_file r <<<'sys_pkg openssh-server'; run_install --role r; assert_line 'apt openssh-server: present'; }
test_bin_on_path_counts_as_present()     { fake_apt; stub docker; role_file r <<<'sys_pkg docker.io --bin docker'; run_install --role r; assert_line 'apt docker.io: present'; }
test_skips_package_without_candidate()   {
  fake_apt --no-candidate apptainer; role_file r <<<$'sys_pkg apptainer\nsys_pkg tree'; run_install --role r
  assert_line 'apt apptainer: skipped \(no install candidate\)'; assert_called '^apt-get install -y tree \('; assert_line 'apt tree: installed'
}
test_root_runs_without_sudo()            { fake_apt --uid 0 --sudo absent; role_file r <<<'sys_pkg tree'; run_install --role r; assert_not_called '^sudo'; assert_called '^apt-get install -y tree \(DEBIAN_FRONTEND=noninteractive\)$'; }
test_no_sudo_non_root()                  { fake_apt --sudo absent; role_file r <<<'sys_pkg tree'; run_install --role r; assert_line 'apt tree: failed \(needs root: no sudo\)'; }
test_sudo_refused_fails_admin_but_later_roles_run() {
  fake_apt --sudo refuse; role_file adm <<<'sys_pkg direnv'; role_file term <<<'f(){ [ "$1" = install ]; }; adhoc direnv f'
  run_install --role adm --role term --soft-fail
  assert_line 'apt direnv: failed \(apt-get update failed\)'; assert_line 'adhoc direnv: installed'; assert_status 0
}
test_without_apt_get_skips()             { role_file r <<<'sys_pkg tree'; run_install --role r; assert_line 'apt tree: skipped \(no apt-get\)'; assert_status 0; }
test_dry_run_has_no_side_effects()       { fake_apt; role_file r <<<'sys_pkg tree'; run_install --role r --dry-run; assert_line 'apt tree: would install'; assert_not_called '^(sudo|apt-get)'; }
test_failed_install_reports_failed()     { fake_apt --install-exit 100; role_file r <<<'sys_pkg tree'; run_install --role r; assert_line 'apt tree: failed'; assert_status 1; }
