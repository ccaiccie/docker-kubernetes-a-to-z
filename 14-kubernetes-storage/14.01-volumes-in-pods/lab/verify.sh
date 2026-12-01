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
check restart_count_after_kill 1 'container restarted once'
check container_fs_file_after_restart gone 'file in the container filesystem: gone'
check emptydir_file_after_restart in-emptydir 'file in the emptyDir: survived'
check emptydir_on_node in-emptydir 'emptyDir is a directory under /var/lib/kubelet/pods/UID'
check emptydir_fs_type ext4 "default medium: the node's disk"
check emptydir_dir_after_pod_deleted deleted 'deleted with the pod'
check emptydir_new_pod_same_name '0 files' 'a new pod, same name: empty'
check web_serves_writer_file 'update N from writer' 'nginx serves what the writer container wrote'
check web_content_changes yes '...and it keeps changing'
check web_mount_read_only read-only "web's mount is read-only"
check memory_fs_type tmpfs 'medium: Memory is tmpfs'
check write_30MiB '30 MiB' '30 MiB under a 64Mi limit: fine'
check memory_container_restarted yes '100 MiB: the container was killed'
check memory_pod_state CrashLoopBackOff '...and is stuck in CrashLoopBackOff'
check memory_restart_failure 'StartError: out-of-memory' '...because the tmpfs data still counts against the limit'
check memory_recreated_pod 'Running files=0' 'deleting the pod clears it'
check sizelimit_reason 'Failed Evicted' 'sizeLimit exceeded: pod evicted'
check sizelimit_message 'Usage of EmptyDir volume "cap" exceeds the limit "10Mi". ' '...with a clear message'
between sizelimit_seconds_to_evict 1 150 '...within the kubelet eviction check'
check file_on_worker_node written-by-host-a 'hostPath writes land on the node'
check host_b_sees nothing 'same spec on another node: different data'
check file_after_pod_deleted written-by-host-a 'hostPath data outlives the pod'
check host_missing_status ContainerCreating 'type: File for a missing file: pod never starts'
check host_missing_event 'hostPath type check failed, /srv/does-not-exist.conf is not a file' '...FailedMount: type check failed'
check peek_kubelet_pem_files 4 "hostPath exposes the kubelet's credential files"
check peek_containerd_socket socket '...and the containerd socket'
check projected_files api-key,cpu-limit-millicores,labels,mode,token 'projected: four sources, one directory'
check projected_mode demo '...ConfigMap key'
check projected_cpu_limit 250 '...downward API: CPU limit in millicores'
check projected_labels 'app="proj" tier="backend"' '...downward API: labels'
check token_claims 'aud=demo-audience lifetime=600s' '...service account token: our audience, 10 minutes'
between labels_file_updated_seconds 0 150 'label change reaches the labels file'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
