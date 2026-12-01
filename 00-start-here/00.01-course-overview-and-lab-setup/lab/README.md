# Lab 00.01: Setup Check

`check-setup.sh` is **read-only**: it installs nothing and changes nothing. It prints PASS (ready), WARN (needed in a later module) or FAIL (needed now), plus your OS, memory and CPU count.

```bash
./check-setup.sh
```

Result on the course's lab machine (Ubuntu 24.04.5, 31 GiB, 8 CPUs): **6 pass · 3 warn · 0 fail**. Docker Engine 29.10.1, buildx v0.39.1, Compose 5.8.1, curl and git pass. kind, kubectl and helm show WARN (needed from modules 08 and 19).

---

## Install Docker Engine on Ubuntu (official apt repository method)
Copied from https://docs.docker.com/engine/install/ubuntu/ on 2026-11-27. **Always check that page for the current commands.**

```bash
# 1. Remove conflicting unofficial packages (safe if none are installed)
for pkg in docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc; do sudo apt-get remove -y $pkg; done

# 2. Add Docker's apt repository
sudo apt update
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources <<SRC
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
SRC
sudo apt update

# 3. Install
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# 4. Verify
sudo systemctl status docker
sudo docker run hello-world
```

## Run docker without sudo (post-install)
From https://docs.docker.com/engine/install/linux-postinstall/:
```bash
sudo groupadd docker          # may already exist
sudo usermod -aG docker $USER
newgrp docker                 # or log out and back in
docker run hello-world
```
> ⚠ "The `docker` group grants root-level privileges to the user." Only add people you'd trust with root on that machine. The alternative is rootless mode: https://docs.docker.com/engine/security/rootless/

## Windows / Mac
Install Docker Desktop (https://docs.docker.com/desktop/). On Windows use the WSL 2 backend and run the labs inside a WSL Linux shell.
Licensing: free for personal use, education and small businesses. Commercial use at organizations with 250+ employees or US$10M+ annual revenue needs a paid subscription (Docker Subscription Service Agreement).

## Later: kubectl, kind, helm
Installed together in lesson 08.03. Official pages: https://kubernetes.io/docs/tasks/tools/ · https://kind.sigs.k8s.io/docs/user/quick-start/ · https://helm.sh/docs/intro/install/
