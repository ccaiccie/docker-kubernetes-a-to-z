# Docker & Kubernetes A to Z: Hands-On Labs

The labs for **Docker & Kubernetes A to Z**, a beginner-to-advanced video course (80 lessons, 22 modules) from [techtohire](https://www.techtohire.com). Every lesson has a narrated video and a lab in this repository. Each video's description links straight to its lab.

Each lab runs **on your own computer**: no cloud account and no bill.

## What you need

- Docker Engine (Linux) or Docker Desktop (Mac/Windows). Lesson [00.01](00-start-here/00.01-course-overview-and-lab-setup/lab) has a read-only setup check and install notes.
- From module 08 on: [kind](https://kind.sigs.k8s.io/) and [kubectl](https://kubernetes.io/docs/tasks/tools/). Module 19 adds [Helm](https://helm.sh/).
- Bash. On Windows, use WSL2.

## How every lab works

```bash
cd <module>/<lesson>/lab
./lab.sh       # builds or pulls what it needs, runs the experiments, writes results.txt
./verify.sh    # checks results.txt and prints PASS/FAIL per check
./cleanup.sh   # removes everything the lab created
```

- Labs name everything they create with their own prefix (containers, networks, images, kind clusters) and clean up only those. They never prune.
- Kubernetes labs use their own kubeconfig in `work/` and never touch `~/.kube/config`.
- Ports the labs publish are bound to `127.0.0.1` only.
- Run one Kubernetes lab at a time: two kind clusters at once can exhaust the host's inotify limits.
- Each lab's `README.md` lists the steps, what to look for, and the results measured when the video was recorded.

## Lessons

### 00 · [Start Here](00-start-here)

| Lesson | Title | Lab |
|---|---|---|
| 00.01 | Course Overview and Lab Setup | [lab](00-start-here/00.01-course-overview-and-lab-setup/lab) |

### 01 · [Foundations (no experience needed)](01-foundations)

| Lesson | Title | Lab |
|---|---|---|
| 01.01 | Linux Essentials | [lab](01-foundations/01.01-linux-essentials/lab) |
| 01.02 | Networking Essentials | [lab](01-foundations/01.02-networking-essentials/lab) |
| 01.03 | TLS and Certificates | [lab](01-foundations/01.03-tls-and-certificates/lab) |
| 01.04 | Load Balancing Fundamentals | [lab](01-foundations/01.04-load-balancing-fundamentals/lab) |
| 01.05 | Proxies, NAT and Firewalls | [lab](01-foundations/01.05-proxies-nat-and-firewalls/lab) |
| 01.06 | YAML, JSON and APIs | [lab](01-foundations/01.06-yaml-json-and-apis/lab) |

### 02 · [Docker Fundamentals](02-docker-fundamentals)

| Lesson | Title | Lab |
|---|---|---|
| 02.01 | Containers and Docker from Zero | [lab](02-docker-fundamentals/02.01-containers-from-zero/lab) |
| 02.02 | Container Lifecycle Deep Dive | [lab](02-docker-fundamentals/02.02-container-lifecycle-deep-dive/lab) |
| 02.03 | Registries and Image Management | [lab](02-docker-fundamentals/02.03-registries-and-image-management/lab) |

### 03 · [Building Images](03-building-images)

| Lesson | Title | Lab |
|---|---|---|
| 03.01 | Dockerfile Basics | [lab](03-building-images/03.01-dockerfile-basics/lab) |
| 03.02 | Layers and the Build Cache | [lab](03-building-images/03.02-layers-and-build-cache/lab) |
| 03.03 | Multi-Stage Builds and Small Images | [lab](03-building-images/03.03-multi-stage-and-small-images/lab) |
| 03.04 | Tagging, Versioning and Multi-Arch Images | [lab](03-building-images/03.04-tagging-versioning-multi-arch/lab) |

### 04 · [Docker Networking](04-docker-networking)

| Lesson | Title | Lab |
|---|---|---|
| 04.01 | Docker Network Drivers | [lab](04-docker-networking/04.01-network-drivers/lab) |
| 04.02 | User-Defined Networks and DNS | [lab](04-docker-networking/04.02-user-networks-and-dns/lab) |
| 04.03 | Port Publishing, iptables and Firewalls | [lab](04-docker-networking/04.03-ports-iptables-and-firewalls/lab) |
| 04.04 | Reverse Proxy and Load Balancing | [lab](04-docker-networking/04.04-reverse-proxy-and-load-balancing/lab) |

### 05 · [Docker Storage](05-docker-storage)

| Lesson | Title | Lab |
|---|---|---|
| 05.01 | Docker Volumes | [lab](05-docker-storage/05.01-volumes/lab) |
| 05.02 | Bind Mounts, tmpfs and Read-Only File Systems | [lab](05-docker-storage/05.02-bind-mounts-and-tmpfs/lab) |
| 05.03 | Databases in Containers, Backup and Restore | [lab](05-docker-storage/05.03-databases-backup-restore/lab) |

### 06 · [Docker Compose](06-docker-compose)

| Lesson | Title | Lab |
|---|---|---|
| 06.01 | Docker Compose Basics | [lab](06-docker-compose/06.01-compose-basics/lab) |
| 06.02 | Multi-Service Applications | [lab](06-docker-compose/06.02-multi-service-apps/lab) |
| 06.03 | Compose Development Workflows | [lab](06-docker-compose/06.03-compose-dev-workflows/lab) |

### 07 · [Container Security](07-container-security)

| Lesson | Title | Lab |
|---|---|---|
| 07.01 | Least-Privilege Containers | [lab](07-container-security/07.01-least-privilege-containers/lab) |
| 07.02 | Secrets Handling | [lab](07-container-security/07.02-secrets-handling/lab) |
| 07.03 | Image Scanning and the Supply Chain | [lab](07-container-security/07.03-image-scanning-and-supply-chain/lab) |

### 08 · [Kubernetes Fundamentals](08-kubernetes-fundamentals)

| Lesson | Title | Lab |
|---|---|---|
| 08.01 | Why Kubernetes | [lab](08-kubernetes-fundamentals/08.01-why-kubernetes/lab) |
| 08.02 | Cluster Architecture | [lab](08-kubernetes-fundamentals/08.02-cluster-architecture/lab) |
| 08.03 | kind and kubectl | [lab](08-kubernetes-fundamentals/08.03-kind-and-kubectl/lab) |
| 08.04 | Objects, YAML, Labels and Namespaces | [lab](08-kubernetes-fundamentals/08.04-objects-yaml-labels-namespaces/lab) |

### 09 · [Workloads](09-workloads)

| Lesson | Title | Lab |
|---|---|---|
| 09.01 | Pods | [lab](09-workloads/09.01-pods/lab) |
| 09.02 | ReplicaSets and Deployments | [lab](09-workloads/09.02-replicasets-and-deployments/lab) |
| 09.03 | Rolling Updates and Rollbacks | [lab](09-workloads/09.03-rolling-updates-and-rollbacks/lab) |
| 09.04 | DaemonSets, Jobs and CronJobs | [lab](09-workloads/09.04-daemonsets-jobs-cronjobs/lab) |
| 09.05 | StatefulSets | [lab](09-workloads/09.05-statefulsets/lab) |

### 10 · [Kubernetes Networking Fundamentals](10-kubernetes-networking-fundamentals)

| Lesson | Title | Lab |
|---|---|---|
| 10.01 | The Network Model and CNI | [lab](10-kubernetes-networking-fundamentals/10.01-network-model-and-cni/lab) |
| 10.02 | Services: ClusterIP and NodePort | [lab](10-kubernetes-networking-fundamentals/10.02-services-clusterip-nodeport/lab) |
| 10.03 | kube-proxy Internals | [lab](10-kubernetes-networking-fundamentals/10.03-kube-proxy-internals/lab) |
| 10.04 | DNS and Service Discovery | [lab](10-kubernetes-networking-fundamentals/10.04-dns-and-service-discovery/lab) |
| 10.05 | Dual-Stack and Topology | [lab](10-kubernetes-networking-fundamentals/10.05-dual-stack-and-topology/lab) |

### 11 · [Traffic Into the Cluster: Load Balancers, Ingress & Gateway API](11-traffic-into-the-cluster)

| Lesson | Title | Lab |
|---|---|---|
| 11.01 | LoadBalancer Services | [lab](11-traffic-into-the-cluster/11.01-loadbalancer-services/lab) |
| 11.02 | Cloud Load Balancers | [lab](11-traffic-into-the-cluster/11.02-cloud-load-balancers/lab) |
| 11.03 | Bare-Metal and Local Load Balancers | [lab](11-traffic-into-the-cluster/11.03-bare-metal-and-local-load-balancers/lab) |
| 11.04 | Ingress Explained | [lab](11-traffic-into-the-cluster/11.04-ingress-explained/lab) |
| 11.05 | Ingress TLS and Annotations | [lab](11-traffic-into-the-cluster/11.05-ingress-tls-and-annotations/lab) |
| 11.06 | Gateway API for Beginners | [lab](11-traffic-into-the-cluster/11.06-gateway-api-for-beginners/lab) |
| 11.07 | Gateway API Traffic Management | [lab](11-traffic-into-the-cluster/11.07-gateway-api-traffic-management/lab) |
| 11.08 | Exposing TCP, UDP and gRPC | [lab](11-traffic-into-the-cluster/11.08-exposing-tcp-udp-grpc/lab) |

### 12 · [Network Security: Network Policies, Egress & Service Mesh](12-network-security-and-policies)

| Lesson | Title | Lab |
|---|---|---|
| 12.01 | Network Policy Basics | [lab](12-network-security-and-policies/12.01-network-policies-basics/lab) |
| 12.02 | Ingress Policies in Depth | [lab](12-network-security-and-policies/12.02-ingress-policies-in-depth/lab) |
| 12.03 | Egress Policies | [lab](12-network-security-and-policies/12.03-egress-policies/lab) |
| 12.04 | Network Policy Patterns and Testing | [lab](12-network-security-and-policies/12.04-policy-patterns-and-testing/lab) |
| 12.05 | Cluster Network Policies | [lab](12-network-security-and-policies/12.05-cluster-network-policies/lab) |
| 12.06 | Egress Gateways and NAT | [lab](12-network-security-and-policies/12.06-egress-gateways-and-nat/lab) |
| 12.07 | Service Mesh Basics | [lab](12-network-security-and-policies/12.07-service-mesh-basics/lab) |

### 13 · [Configuration](13-configuration)

| Lesson | Title | Lab |
|---|---|---|
| 13.01 | ConfigMaps | [lab](13-configuration/13.01-configmaps/lab) |
| 13.02 | Secrets | [lab](13-configuration/13.02-secrets/lab) |

### 14 · [Kubernetes Storage](14-kubernetes-storage)

| Lesson | Title | Lab |
|---|---|---|
| 14.01 | Volumes in Pods | [lab](14-kubernetes-storage/14.01-volumes-in-pods/lab) |
| 14.02 | PersistentVolumes, Claims and StorageClasses | [lab](14-kubernetes-storage/14.02-pv-pvc-storageclass/lab) |
| 14.03 | Stateful Data Patterns | [lab](14-kubernetes-storage/14.03-stateful-data-patterns/lab) |

### 15 · [Scheduling & Resources](15-scheduling-and-resources)

| Lesson | Title | Lab |
|---|---|---|
| 15.01 | Requests, Limits and QoS | [lab](15-scheduling-and-resources/15.01-requests-limits-qos/lab) |
| 15.02 | Affinity, Taints and Tolerations | [lab](15-scheduling-and-resources/15.02-affinity-taints-tolerations/lab) |
| 15.03 | ResourceQuota and LimitRange | [lab](15-scheduling-and-resources/15.03-quotas-and-limitranges/lab) |

### 16 · [Kubernetes Security](16-kubernetes-security)

| Lesson | Title | Lab |
|---|---|---|
| 16.01 | RBAC and Service Accounts | [lab](16-kubernetes-security/16.01-rbac-and-service-accounts/lab) |
| 16.02 | Pod Security | [lab](16-kubernetes-security/16.02-pod-security/lab) |
| 16.03 | Cluster Hardening Basics | [lab](16-kubernetes-security/16.03-cluster-hardening-basics/lab) |

### 17 · [Reliability & Scaling](17-reliability-and-scaling)

| Lesson | Title | Lab |
|---|---|---|
| 17.01 | Health Probes | [lab](17-reliability-and-scaling/17.01-health-probes/lab) |
| 17.02 | Autoscaling | [lab](17-reliability-and-scaling/17.02-autoscaling/lab) |
| 17.03 | Disruptions and Availability | [lab](17-reliability-and-scaling/17.03-disruptions-and-availability/lab) |

### 18 · [Observability & Troubleshooting](18-observability-and-troubleshooting)

| Lesson | Title | Lab |
|---|---|---|
| 18.01 | Logs, Events and Describe | [lab](18-observability-and-troubleshooting/18.01-logs-events-describe/lab) |
| 18.02 | Metrics and Monitoring | [lab](18-observability-and-troubleshooting/18.02-metrics-and-monitoring/lab) |
| 18.03 | Troubleshooting Pods | [lab](18-observability-and-troubleshooting/18.03-troubleshooting-pods/lab) |
| 18.04 | Troubleshooting Networking | [lab](18-observability-and-troubleshooting/18.04-troubleshooting-networking/lab) |

### 19 · [Packaging & Delivery](19-packaging-and-delivery)

| Lesson | Title | Lab |
|---|---|---|
| 19.01 | Helm | [lab](19-packaging-and-delivery/19.01-helm/lab) |
| 19.02 | Kustomize | [lab](19-packaging-and-delivery/19.02-kustomize/lab) |
| 19.03 | GitOps and CI/CD | [lab](19-packaging-and-delivery/19.03-gitops-and-cicd/lab) |

### 20 · [Capstone](20-capstone)

| Lesson | Title | Lab |
|---|---|---|
| 20.01 | Capstone Build | [lab](20-capstone/20.01-capstone-build/lab) |
| 20.02 | Production Readiness | [lab](20-capstone/20.02-production-readiness/lab) |

### 21 · [Advanced Topics](21-advanced-topics)

| Lesson | Title | Lab |
|---|---|---|
| 21.01 | Gateway API Migration from Ingress NGINX | [lab](21-advanced-topics/21.01-gateway-api-migration-from-ingress-nginx/lab) |

## Help

Questions about a lesson? Submit a request at https://www.techtohire.com/about. Courses: https://learn.techtohire.com · Free daily quiz: https://quiz.techtohire.com
