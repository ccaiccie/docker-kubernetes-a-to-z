# Lab 14.03: Stateful Data Patterns

PostgreSQL on a three-node kind cluster. The lab runs a single-instance StatefulSet on local-path storage, then:
- restarts it gracefully, and crashes it with SIGKILL
- scales it to two replicas, to show that this isn't replication
- protects it with a PodDisruptionBudget, then drains its node without one
- backs it up with an in-cluster CronJob
- destroys it completely and restores it from an off-cluster dump

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `postgres:15-alpine` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. The database lives inside the kind nodes. The off-cluster dump goes to `work/shop.sql`, and cleanup deletes it.
- The password in `k8s/pg.yaml` (`lab-only-password`) is a lab value. Don't reuse it.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 52 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `kind.yaml`: 1 control plane and 2 workers
- `pg.yaml`: Secret `pg`, headless Service `pg` and StatefulSet `pg`. It has 1 replica, uses postgres:15-alpine with a `pg_isready` readiness probe, and claims 1Gi from the default class.
- `pdb.yaml`: PodDisruptionBudget `pg`, `maxUnavailable: 0`
- `backup-cronjob.yaml`: claim `backups` and CronJob `pg-backup`, which runs `pg_dump` at 02:00 into a dated file

## What I measured (3 runs, 52/52 each)

| Step | Result |
|---|---|
| 1. deploy | Ready in 28–49 s. `data-pg-0` was Bound (standard, 1Gi), the server was 15.13, the password appeared 0 times in the pod spec, and `pg-0.pg.default.svc.cluster.local` resolved. |
| 2. data | 10,000 rows, fingerprint `10000:046261c1ff9229f5c260fc1d28e4ef94` (count + md5 of all rows). |
| 3. graceful | After `kubectl delete pod`, the log showed `received fast shutdown request` and then `database system is shut down`. The new pod was on the same node and Ready in 11–14 s. It logged `database system was shut down at`, and the data was the same. |
| 4. crash | 10,500 committed rows, then SIGKILL from the node. Exit code 137, restartCount 1. The log showed `database system was interrupted`, then `automatic recovery in progress` and `redo starts at`. The data was the same. |
| 5. replicas: 2 | `data-pg-1` was created, and pg-1 had `relation "orders" does not exist`. The Service had 2 endpoints. After scaling back down, both claims remained. |
| 6. PDB and drain | `disruptionsAllowed: 0`. The drain was refused (`Cannot evict pod as it would violate the pod's disruption budget`), and the node was cordoned while pg kept Running. With the PDB removed, the drain succeeded and pg-0 stayed Pending (`didn't match PersistentVolume's node affinity`) while the other worker was Ready. After uncordon, it was back in 14–15 s with the same data. |
| 7. CronJob | A manual run succeeded and wrote `/backups/shop-DATE-TIME.sql`. The backup claim uses reclaim Delete, on a worker of the same cluster. |
| 8. disaster | The dump was complete. 100 rows were added (10,600 in total). After deleting the StatefulSet the claim was kept. After deleting the claim the volume was gone, and the new database was empty. The restore took about 1 s, the fingerprint matched the backup (10,500 rows), and the 100 rows were lost. |
