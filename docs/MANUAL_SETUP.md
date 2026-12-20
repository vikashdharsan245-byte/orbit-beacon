# Cloud & Jenkins Setup Notes

Steps I need to complete on external accounts/servers when deploying live:

---

## 1. Rotate Old Credentials from Initial Commit

In commit `753b60b`, `services/api/.env.production` was committed to Git history. I removed it from the working tree and added `.gitignore` + `.gitleaks.toml`, and I need to make sure:
1. Any environment using the old `POSTGRES_PASSWORD`, `REDIS_PASSWORD`, or `JWT_SECRET` gets fresh values.
2. The old GitHub token from that commit is revoked in **GitHub → Settings → Developer settings → Personal access tokens**.

---

## 2. GitHub Container Registry (GHCR) Token

1. Create a classic PAT in **GitHub → Settings → Developer settings → Personal access tokens** with `write:packages` and `read:packages`.
2. Store it in Jenkins under `ghcr-credentials`.

---

## 3. Cloud VM & Firewall Setup (Ubuntu 24.04)

1. Provision a free-tier Linux VM (e.g., AWS `t3.micro` or OCI Ampere/Micro) with Ubuntu 24.04, Docker Engine, and Docker Compose v2 installed.
2. Point my domain's DNS **A record** (e.g., `beacon.yourdomain.com`) to the VM's public IP.
3. Clone the repo into `/opt/orbit-beacon`, copy `.env.example` to `.env`, and fill in strong production secrets.
4. Run the UFW firewall script so only ports `22`, `80`, and `443` are open:
   ```bash
   sudo ./scripts/setup-firewall.sh
   ```
5. Provision the Let's Encrypt TLS certificate:
   ```bash
   DOMAIN=beacon.yourdomain.com CERTBOT_EMAIL=you@example.com ./scripts/init-letsencrypt.sh
   ```

---

## 4. Jenkins Plugins, Credentials & Webhook

### Plugins
- Git, GitHub, Pipeline (`workflow-aggregator`), Docker Pipeline, SSH Agent (`ssh-agent`), Credentials Binding, Timestamper, Workspace Cleanup (`ws-cleanup`).

### Credentials (`Manage Jenkins → Credentials → System → Global`)

| Credential ID | Type | Value |
|---|---|---|
| `ghcr-credentials` | Username with password | `vikashdharsan245-byte` + GHCR PAT |
| `deploy-ssh-key` | SSH Username with private key | Private key for the VM deploy user |
| `deploy-vm-host` | Secret text | Public IP or DNS of the cloud VM |
| `deploy-vm-user` | Secret text | SSH username (e.g. `ubuntu` or `deploy`) |
| `deploy-known-hosts` | Secret text | Output of `ssh-keyscan -H <VM_PUBLIC_IP>` |
| `deploy-app-url` | Secret text | `https://beacon.yourdomain.com` |

### GitHub Webhook
1. In **GitHub Repo → Settings → Webhooks → Add webhook**, set Payload URL to `http://<JENKINS_URL>/github-webhook/`, Content type `application/json`, event `push`.
2. In the Jenkins Pipeline job, enable **GitHub hook trigger for GITScm polling** pointing to `Jenkinsfile` on `main`.
