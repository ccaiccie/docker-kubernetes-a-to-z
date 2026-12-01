#!/usr/bin/env bash
# A small production-readiness audit for the Deployments in one namespace (default: ready).
# Prints PASS/FAIL per check and a score. It is a teaching aid, not a complete policy engine.
NS=${1:-ready}
J=$(kubectl -n "$NS" get deploy -o json); P=$(kubectl -n "$NS" get pdb -o json); NP=$(kubectl -n "$NS" get networkpolicy -o json)
PSA=$(kubectl get ns "$NS" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')
pass=0; total=0
chk() { total=$((total+1)); if [ "$2" = true ]; then pass=$((pass+1)); echo "PASS  $1"; else echo "FAIL  $1"; fi; }
q() { echo "$J" | jq -r "$1"; }
chk "at least 2 replicas"                 "$(q '[.items[].spec.replicas >= 2] | all')"
chk "CPU and memory requests"             "$(q '[.items[].spec.template.spec.containers[] | .resources.requests.cpu != null and .resources.requests.memory != null] | all')"
chk "memory limit"                        "$(q '[.items[].spec.template.spec.containers[] | .resources.limits.memory != null] | all')"
chk "readiness probe"                     "$(q '[.items[].spec.template.spec.containers[] | .readinessProbe != null] | all')"
chk "liveness probe"                      "$(q '[.items[].spec.template.spec.containers[] | .livenessProbe != null] | all')"
chk "image tag is not latest"             "$(q '[.items[].spec.template.spec.containers[].image | (contains(":") and (endswith(":latest") | not))] | all')"
chk "runs as non-root"                    "$(q '[.items[].spec.template.spec | (.securityContext.runAsNonRoot == true) or ([.containers[].securityContext.runAsNonRoot] | all)] | all')"
chk "no privilege escalation"             "$(q '[.items[].spec.template.spec.containers[] | .securityContext.allowPrivilegeEscalation == false] | all')"
chk "read-only root filesystem"           "$(q '[.items[].spec.template.spec.containers[] | .securityContext.readOnlyRootFilesystem == true] | all')"
chk "capabilities dropped"                "$(q '[.items[].spec.template.spec.containers[] | (.securityContext.capabilities.drop // []) | index("ALL") != null] | all')"
chk "spread across nodes"                 "$(q '[.items[].spec.template.spec | (.topologySpreadConstraints != null) or (.affinity.podAntiAffinity != null)] | all')"
chk "PodDisruptionBudget"                 "$( [ "$(echo "$P" | jq '.items | length')" -gt 0 ] && echo true || echo false)"
chk "NetworkPolicy in the namespace"      "$( [ "$(echo "$NP" | jq '.items | length')" -gt 0 ] && echo true || echo false)"
chk "Pod Security enforce=restricted"     "$( [ "$PSA" = restricted ] && echo true || echo false)"
echo "score $pass/$total"
