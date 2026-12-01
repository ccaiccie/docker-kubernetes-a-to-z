#!/usr/bin/env bash
# Checks results.txt from ./lab.sh. Exit code 0 only if every check passes.
cd "$(dirname "$0")"
R=results.txt
[ -f "$R" ] || { echo "run ./lab.sh first"; exit 1; }
pass=0; fail=0
v() { grep -m1 "^$1=" "$R" | cut -d= -f2-; }
ok() { echo "PASS  $1"; pass=$((pass+1)); }
no() { echo "FAIL  $1 (got '$2')"; fail=$((fail+1)); }
check() { if [ "$(v "$1")" = "$2" ]; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
between() { x=$(v "$1"); if [ "$x" -ge "$2" ] 2>/dev/null && [ "$x" -le "$3" ]; then ok "$4"; else no "$4" "$x"; fi; }
check plain_id 'uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)' 'default: runs as root'
check plain_capeff 00000000a80425fb '...with the runtime default capabilities'
check plain_nonewprivs 0 '...no_new_privs off'
check plain_seccomp 0 '...no seccomp filter'
check plain_write_root writable '...writable root filesystem'
check as_user_id 'uid=1000 gid=3000 groups=2000,3000' 'runAsUser/runAsGroup/fsGroup applied'
check as_user_file 1000:2000 '...new files owned by uid 1000, group 2000 (fsGroup)'
check as_user_dir_group 2000 '...volume group-owned by fsGroup'
check nonroot_only_reason CreateContainerConfigError 'runAsNonRoot with a root image: does not start'
check nonroot_only_message 'container has runAsNonRoot and image will run as root' '...with a clear message'
check readonly_root 'Read-only file system' 'readOnlyRootFilesystem: / not writable'
check readonly_tmp writable '...an emptyDir at /tmp still is'
check hardened_capeff 0000000000000000 'drop ALL: no capabilities'
check hardened_nonewprivs 1 'allowPrivilegeEscalation false: no_new_privs'
check hardened_seccomp 2 'seccompProfile RuntimeDefault: filter mode'
check hardened_chown 'Operation not permitted' '...even root cannot chown'
check plain_chown allowed 'default root can chown'
check privileged_capeff 000001ffffffffff 'privileged: every capability'
check privileged_dev_count_vs_plain more '...more device files'
check privileged_sees_node_disk yes "...including the machine's disk devices"
check base_privileged rejected 'baseline namespace: privileged pod rejected'
check base_privileged_msg 'violates PodSecurity "baseline:latest": privileged (container "app" must not set securityContext.privileged=true)' '...with the rule named'
check base_hostpath 'hostPath volumes (volume "h")' 'baseline: hostPath rejected'
check base_plain accepted 'baseline: an ordinary root pod is fine'
check strict_plain rejected 'restricted: the ordinary pod is rejected'
check strict_lists_allowPrivilegeEscalationfalse 1 '...allowPrivilegeEscalation != false'
check strict_lists_unrestrictedcapabilities 1 '...unrestricted capabilities'
check strict_lists_runAsNonRoottrue 1 '...runAsNonRoot != true'
check strict_lists_seccompProfile 1 '...seccompProfile'
check strict_compliant accepted 'restricted: a compliant pod is accepted'
check compliant_id 'uid=1000 gid=0(root) groups=0(root)' '...running as uid 1000'
check deploy_created legacy 'non-compliant Deployment is created'
check deploy_pods 0 '...but has no pods'
check deploy_event 'violates PodSecurity "restricted:latest"' '...ReplicaSet FailedCreate names the violation'
check trial_warning 'Warning: would violate PodSecurity "restricted:latest"' 'warn=restricted: a warning'
check trial_created 'pod/root-pod created' '...but enforce=baseline lets it in'
check dry_run_warning 'existing pods in namespace "trial" violate the new PodSecurity enforce level "restricted:latest"' 'dry-run label change lists violations'
check dry_run_names_pod 1 '...naming the pod'
check trial_label_unchanged baseline '...without changing the label'
check default_ns_labels 0 'default namespace has no Pod Security labels'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
