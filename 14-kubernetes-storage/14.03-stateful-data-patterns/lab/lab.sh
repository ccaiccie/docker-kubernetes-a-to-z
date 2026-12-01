#!/usr/bin/env bash
# Lesson 14.03 lab: running a database on Kubernetes. A PostgreSQL StatefulSet on local-path storage:
# graceful vs crash restarts, why replicas: 2 isn't replication, a PodDisruptionBudget and a node drain,
# an in-cluster backup CronJob, and a full disaster: delete the claim, restore from an off-cluster dump.
# Creates the kind cluster "db" (1 control plane + 2 workers). No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
PG=postgres:15-alpine
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
sql() { k exec "${2:-pg-0}" -c postgres -- psql -U postgres -d shop -tAq -c "$1"; }
fp() { sql "SELECT count(*) || ':' || md5(string_agg(id || ',' || item || ',' || qty, ';' ORDER BY id)) FROM orders" "${1:-pg-0}"; }
ready() { k wait --for=condition=Ready pod/"$1" --timeout="${2:-180s}" >/dev/null; }
wait_gone() { for _ in $(seq 120); do k get pod "$1" -o jsonpath='{.metadata.uid}' 2>/dev/null | grep -qx "$2" || return 0; sleep 1; done; return 1; }
uid() { k get pod "$1" -o jsonpath='{.metadata.uid}'; }
node_of() { k get pod "$1" -o jsonpath='{.spec.nodeName}'; }

for img in "$PG" "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name db --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name db >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image "$PG" --name db >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. A PostgreSQL StatefulSet"
T0=$(date +%s); k apply -f "$K8S/pg.yaml" >/dev/null
for _ in $(seq 60); do k get pod pg-0 >/dev/null 2>&1 && break; sleep 1; done; ready pg-0
rec first_ready_seconds "$(( $(date +%s) - T0 ))"
rec server_version "$(sql 'SHOW server_version' | cut -d' ' -f1)"
rec claim "$(k get pvc data-pg-0 -o jsonpath='{.status.phase} {.spec.storageClassName} {.status.capacity.storage}')"
rec password_in_pod_spec "$(k get pod pg-0 -o json | grep -c 'lab-only-password' || true)"
rec readiness_probe "$(k get pod pg-0 -o jsonpath='{.spec.containers[0].readinessProbe.exec.command}' | jq -r 'join(" ")')"
rec dns_name_resolves "$(k exec pg-0 -c postgres -- sh -c 'getent hosts pg-0.pg.default.svc.cluster.local >/dev/null && echo yes || echo no')"

step "2. Some data"
sql "CREATE TABLE orders (id int PRIMARY KEY, item text NOT NULL, qty int NOT NULL)"
sql "INSERT INTO orders SELECT g, 'item-' || (g % 97), 1 + g % 5 FROM generate_series(1, 10000) g"
FP1=$(fp); rec fingerprint_loaded "$FP1"

step "3. A graceful restart: delete the pod"
NODE1=$(node_of pg-0); U=$(uid pg-0)
(k logs -f pg-0 -c postgres 2>&1 | cat > "$W/pg-0-graceful.log") & LP=$!
sleep 2; T0=$(date +%s); k delete pod pg-0 --wait=false >/dev/null
wait_gone pg-0 "$U"; sleep 1; kill $LP 2>/dev/null || true; wait $LP 2>/dev/null || true
for _ in $(seq 60); do k get pod pg-0 >/dev/null 2>&1 && break; sleep 1; done; ready pg-0
rec graceful_restart_seconds "$(( $(date +%s) - T0 ))"
rec shutdown_request "$(grep -o 'received [a-z]* shutdown request' "$W/pg-0-graceful.log" | head -1)"
rec shutdown_clean "$(grep -q 'database system is shut down' "$W/pg-0-graceful.log" && echo yes || echo no)"
rec same_node_after_delete "$( [ "$(node_of pg-0)" = "$NODE1" ] && echo yes || echo no)"
rec startup_after_graceful "$(k logs pg-0 -c postgres | grep -o 'database system was shut down at' | head -1)"
rec fingerprint_after_graceful "$( [ "$(fp)" = "$FP1" ] && echo same || echo changed)"

step "4. A crash: SIGKILL the server process"
sql "INSERT INTO orders SELECT g, 'late-' || g, 1 FROM generate_series(10001, 10500) g"
FP2=$(fp); rec fingerprint_before_crash "${FP2%%:*} rows"
CID=$(k get pod pg-0 -o jsonpath='{.status.containerStatuses[0].containerID}' | sed 's|.*://||')
NODE=$(node_of pg-0); R0=$(k get pod pg-0 -o jsonpath='{.status.containerStatuses[0].restartCount}')
PID=$(dk exec "$NODE" crictl inspect -o go-template --template '{{.info.pid}}' "$CID")
dk exec "$NODE" kill -KILL "$PID"
for _ in $(seq 90); do [ "$(k get pod pg-0 -o jsonpath='{.status.containerStatuses[0].restartCount}')" -gt "$R0" ] && break; sleep 1; done; sleep 2; ready pg-0
rec crash_restart_count "$(k get pod pg-0 -o jsonpath='{.status.containerStatuses[0].restartCount}')"
rec crash_last_exit "$(k get pod pg-0 -o jsonpath='{.status.containerStatuses[0].lastState.terminated.exitCode}')"
k logs pg-0 -c postgres | cat > "$W/pg-0-crash.log"
rec crash_startup "$(grep -o 'database system was interrupted' "$W/pg-0-crash.log" | head -1)"
rec crash_recovery "$(grep -o 'database system was not properly shut down; automatic recovery in progress' "$W/pg-0-crash.log" | head -1)"
rec crash_redo "$(grep -q 'redo starts at' "$W/pg-0-crash.log" && echo 'redo starts at ...' || echo none)"
rec fingerprint_after_crash "$( [ "$(fp)" = "$FP2" ] && echo same || echo changed)"

step "5. replicas: 2 is not replication"
k scale sts pg --replicas=2 >/dev/null
for _ in $(seq 60); do k get pod pg-1 >/dev/null 2>&1 && break; sleep 1; done; ready pg-1
rec pvcs_after_scale_up "$(k get pvc -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n' | grep '^data-' | sort | paste -sd,)"
rec pg_0_rows "$(sql 'SELECT count(*) FROM orders')"
X=$(sql 'SELECT count(*) FROM orders' pg-1 2>&1 || true); rec pg_1_orders_table "$(echo "$X" | grep -o 'relation "orders" does not exist' || echo "exists: $X")"
rec service_endpoints "$(k get endpointslice -l kubernetes.io/service-name=pg -o json | jq '[.items[].endpoints[]] | length')"
k scale sts pg --replicas=1 >/dev/null
for _ in $(seq 90); do k get pod pg-1 >/dev/null 2>&1 || break; sleep 1; done
rec pvcs_after_scale_down "$(k get pvc -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n' | grep -c '^data-')"
k delete pvc data-pg-1 --wait=true >/dev/null

step "6. A PodDisruptionBudget and a node drain"
k apply -f "$K8S/pdb.yaml" >/dev/null; sleep 3
rec pdb_allowed_disruptions "$(k get pdb pg -o jsonpath='{.status.disruptionsAllowed}')"
NODE=$(node_of pg-0)
set +e; k drain "$NODE" --ignore-daemonsets --delete-emptydir-data --timeout=20s 2>&1 | cat > "$W/drain1.log"; D1=${PIPESTATUS[0]}; set -e
rec drain_with_pdb "$( [ $D1 -ne 0 ] && echo refused || echo succeeded)"
rec drain_with_pdb_reason "$(grep -o 'Cannot evict pod as it would violate the pod.s disruption budget' "$W/drain1.log" | head -1)"
rec node_cordoned "$(k get node "$NODE" -o jsonpath='{.spec.unschedulable}')"
rec pg_still_running "$(k get pod pg-0 -o jsonpath='{.status.phase}')"
k delete pdb pg >/dev/null
T0=$(date +%s); k drain "$NODE" --ignore-daemonsets --delete-emptydir-data --timeout=120s 2>&1 | cat > "$W/drain2.log"
rec drain_without_pdb succeeded
for _ in $(seq 60); do k get pod pg-0 >/dev/null 2>&1 && [ "$(k get pod pg-0 -o jsonpath='{.status.phase}')" = Pending ] && break; sleep 1; done
E=""; for _ in $(seq 60); do E=$(k get events --field-selector involvedObject.name=pg-0,reason=FailedScheduling -o jsonpath='{.items[*].message}'); echo "$E" | grep -q "node affinity" && break; sleep 1; done
rec pg_after_drain "$(k get pod pg-0 -o jsonpath='{.status.phase}')"
rec pending_reason "$(echo "$E" | grep -o "didn't match PersistentVolume's node affinity" | head -1)"
rec other_worker_free "$(k get nodes --no-headers | awk -v n="$NODE" '$1!=n && $1 ~ /worker/ {print $2}' | head -1)"
sleep 10; rec still_pending_after_10s "$(k get pod pg-0 -o jsonpath='{.status.phase}')"
k uncordon "$NODE" >/dev/null; ready pg-0
rec downtime_seconds "$(( $(date +%s) - T0 ))"
rec fingerprint_after_drain "$( [ "$(fp)" = "$FP2" ] && echo same || echo changed)"

step "7. An in-cluster backup CronJob"
k apply -f "$K8S/backup-cronjob.yaml" >/dev/null
rec cronjob_schedule "$(k get cronjob pg-backup -o jsonpath='{.spec.schedule}')"
k create job pg-backup-manual --from=cronjob/pg-backup >/dev/null
k wait --for=condition=Complete job/pg-backup-manual --timeout=180s >/dev/null
rec backup_job "$(k get job pg-backup-manual -o jsonpath='{.status.succeeded}') succeeded"
BL=$(k logs job/pg-backup-manual); rec backup_file "$(echo "$BL" | grep -o '/backups/shop-[0-9-]*\.sql' | sed 's/[0-9]\{8\}-[0-9]\{6\}/DATE-TIME/')"
BPV=$(k get pvc backups -o jsonpath='{.spec.volumeName}')
rec backup_claim_reclaim "$(k get pv "$BPV" -o jsonpath='{.spec.persistentVolumeReclaimPolicy}')"
rec backup_on_node "$(k get pv "$BPV" -o jsonpath='{.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}' | grep -q worker && echo 'a worker node, inside the cluster' || echo other)"

step "8. Disaster: delete the claim, restore from an off-cluster dump"
k exec pg-0 -c postgres -- pg_dump -U postgres shop | cat > "$W/shop.sql"
rec dump_ends_cleanly "$(tail -5 "$W/shop.sql" | grep -c 'PostgreSQL database dump complete')"
rec dump_has_copy "$(grep -c '^COPY public.orders' "$W/shop.sql")"
sql "INSERT INTO orders SELECT g, 'after-backup-' || g, 1 FROM generate_series(10501, 10600) g"
rec rows_before_disaster "$(sql 'SELECT count(*) FROM orders')"
PV0=$(k get pvc data-pg-0 -o jsonpath='{.spec.volumeName}')
k delete sts pg --wait=true >/dev/null; k delete pod pg-0 --wait=true --ignore-not-found >/dev/null
rec pvc_after_sts_deleted "$(k get pvc data-pg-0 -o jsonpath='{.status.phase}')"
k delete pvc data-pg-0 --wait=true >/dev/null
for _ in $(seq 60); do k get pv "$PV0" >/dev/null 2>&1 || break; sleep 1; done
rec pv_after_pvc_deleted "$(k get pv "$PV0" >/dev/null 2>&1 && echo still-there || echo gone)"
k apply -f "$K8S/pg.yaml" >/dev/null; for _ in $(seq 60); do k get pod pg-0 >/dev/null 2>&1 && break; sleep 1; done; ready pg-0
X=$(sql 'SELECT count(*) FROM orders' 2>&1 || true); rec new_db_orders_table "$(echo "$X" | grep -o 'relation "orders" does not exist' || echo "exists: $X")"
T0=$(date +%s); k exec -i pg-0 -c postgres -- psql -U postgres -d shop -q -v ON_ERROR_STOP=1 < "$W/shop.sql" 2>&1 | cat > "$W/restore.log"
rec restore_seconds "$(( $(date +%s) - T0 ))"
rec fingerprint_after_restore "$( [ "$(fp)" = "$FP2" ] && echo 'same as the backup' || echo changed)"
rec rows_after_restore "$(sql 'SELECT count(*) FROM orders')"
rec rows_lost "$(( $(grep '^rows_before_disaster=' "$OUT" | cut -d= -f2) - $(sql 'SELECT count(*) FROM orders') ))"

echo; echo "results in $OUT"
