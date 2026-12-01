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
check need_container_flag 'Defaulted container "app" out of: app, filelogger' 'two containers: kubectl picks the first and says so'
check stdout_and_stderr '4 of 4 lines are out+err' 'logs contain stdout and stderr'
check has_out '5 out' '...stdout lines'
check has_err '5 err' '...stderr lines'
check tail_3 3 '--tail=3: three lines'
check timestamps 1 '--timestamps: RFC 3339 timestamps'
check since_5s 'only recent lines' '--since=5s: only recent lines'
check all_containers app '--all-containers --prefix: only app writes stdout'
check filelogger_logs '0 lines' 'a container that logs to a file: nothing in kubectl logs'
check file_inside 'lines in /var/log/app.log' '...the lines are inside the container'
check log_dir 0.log 'node: /var/log/pods/NS_POD_UID/CONTAINER/0.log'
check cri_format '<timestamp> <stdout|stderr> F <line>' '...CRI log format'
check containers_symlink 1 '...and a link in /var/log/containers'
check kubelet_rotation 'containerLogMaxSize=10Mi containerLogMaxFiles=5' 'kubelet rotation: 10Mi x 5 files'
check crasher_state 'Error exit=3' 'crashing container: Error, exit 3'
check previous_logs 'FATAL: config file /etc/app.conf not found' '--previous shows the crashed container'
check message_default_policy empty 'default terminationMessagePolicy: no message'
check message_fallback_policy 'FATAL: config file /etc/app.conf not found' 'FallbackToLogsOnError: last log line as the message'
check logs_after_delete 'pods "crasher" not found' 'pod deleted: logs gone'
check badimage_reasons 'BackOff,Failed,Pulling,Scheduled' 'bad image: Scheduled, Pulling, Failed, BackOff events'
check badimage_status 'ErrImagePull or ImagePullBackOff' '...waiting: ErrImagePull/ImagePullBackOff'
check missingcm_event 'configmap "does-not-exist" not found' 'missing ConfigMap: FailedMount event'
check missingcm_status ContainerCreating '...stuck in ContainerCreating'
check warnings_only 'badimage,crasher,missingcm' 'type=Warning events: exactly the broken pods'
check kubectl_events_for works 'kubectl events --for pod/badimage'
check event_ttl 'not set (default 1h)' 'event TTL: default 1 hour'
check describe_sections 'Name,Namespace,Node,Status,Containers,Conditions,Volumes,Events' 'describe: the usual sections'
check describe_waiting 'Reason:ContainerCreating' '...container state'
check describe_has_events 'FailedMount in Events' '...and the events at the bottom'
check apiserver_logs available 'control plane logs: kubectl logs in kube-system'
check scheduler_pod Running '...the scheduler is a static pod too'
check kubelet_journal journald 'kubelet logs: journald on the node'
check kubelet_not_a_pod 0 '...the kubelet is not a pod'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
