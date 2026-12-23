# Setup guide

How to configure a Linux machine (Debian or Ubuntu) and Jenkins to run this pipeline.

Replace these placeholders throughout:

| Placeholder | Meaning | Example |
|---|---|---|
| `<PROJECT_ID>` | Globally unique Google Cloud project ID | `my-org-signing` |
| `<SA_NAME>` | Service account name | `jenkins-signer` |
| `<OWNER>` | GitHub user or organisation, in lowercase | `my-org` |

## How keyless signing works

A traditional signing key lives for years and can be stolen. Keyless signing creates a new key for each signature and discards it afterwards. An identity provider vouches for who is signing.

1. Jenkins authenticates to Google as a service account.
2. Google issues a short-lived identity token intended for Sigstore.
3. cosign creates a temporary key pair in memory.
4. Fulcio, Sigstore's certificate authority, checks the token and issues a certificate valid for about 10 minutes. It binds the temporary key to the service account's email.
5. cosign signs the image digest and records the event in Rekor, the public log.
6. The signature is stored in the registry with the image, and the temporary key is discarded.

> Rekor is public and permanent. The service account email will be visible in it.

## 1. Install the tools

Jenkins needs Git, a JDK (17 or later), Maven, Podman, cosign and the gcloud CLI. The pipeline last ran with Jenkins 2.555.3.

```bash
sudo apt-get update
sudo apt-get install -y git maven podman openjdk-17-jdk
```

**cosign**

```bash
curl -fLO https://github.com/sigstore/cosign/releases/latest/download/cosign-linux-amd64
sudo install -m 0755 cosign-linux-amd64 /usr/local/bin/cosign
cosign version
```

**gcloud**: install it with apt so that Jenkins can find it. A per-user install will not be on the Jenkins `PATH`.

```bash
sudo apt-get install -y apt-transport-https ca-certificates gnupg curl
curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
  | sudo gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg
echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
  | sudo tee /etc/apt/sources.list.d/google-cloud-sdk.list
sudo apt-get update
sudo apt-get install -y google-cloud-cli
```

If Jenkins runs under systemd and cannot find `cosign`, run `sudo systemctl edit jenkins` and add:

```ini
[Service]
Environment="PATH=/usr/local/bin:/usr/bin:/bin"
```

Then run `sudo systemctl restart jenkins`.

## 2. Create the Google service account

```bash
gcloud auth login
gcloud projects create <PROJECT_ID>
gcloud config set project <PROJECT_ID>
gcloud services enable iam.googleapis.com
gcloud iam service-accounts create <SA_NAME> --display-name="Jenkins Cosign Signer"
gcloud iam service-accounts keys create ~/jenkins-signer-key.json \
  --iam-account=<SA_NAME>@<PROJECT_ID>.iam.gserviceaccount.com
```

Do not grant the account any IAM roles. It only needs to prove its identity.

The JSON file is a real credential. Never commit it, and delete it once it is in Jenkins:

```bash
rm ~/jenkins-signer-key.json
```

## 3. Configure Jenkins

**Credentials** (Manage Jenkins → Credentials → System → Global credentials)

| ID | Kind | Value |
|---|---|---|
| `gcp-signer-key` | Secret file | The service account JSON file |
| `ghcr-credentials` | Username with password | GitHub username, and a classic personal access token with `write:packages` |

**Environment variables** (Manage Jenkins → System → Global properties)

| Name | Value |
|---|---|
| `REGISTRY` | `ghcr.io` |
| `IMAGE_NAME` | `<OWNER>/hello-java` |
| `GHCR_CREDENTIALS_ID` | `ghcr-credentials` |
| `GCP_KEY_CREDENTIALS_ID` | `gcp-signer-key` |

The `Jenkinsfile` also reads `GCP_SIGNER_IDENTITY`, `OIDC_ISSUER`, `K3S_NAMESPACE`, `K3S_DEPLOYMENT_NAME` and `K3S_CONTAINER_NAME`. They belonged to the removed verify and deploy stages, and no current stage uses them.

**Job**: create a Pipeline job, choose *Pipeline script from SCM*, and set the repository URL, branch `*/main` and script path `Jenkinsfile`. Start it with **Build Now**.

## 4. Check the result

A successful signing stage ends with:

```text
Generating ephemeral keys...
Signing artifact...
Pushing signature to: ghcr.io/<OWNER>/hello-java
```

Then follow the [verification guide](verification.md).

## Why Podman uses the Docker config path

cosign looks for registry credentials in `~/.docker/config.json`, but Podman saves them elsewhere by default. The push stage therefore passes `--authfile=$HOME/.docker/config.json`. Without it, the image push works but signing fails with `UNAUTHORIZED`.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `cosign: command not found` | `/usr/local/bin` is not on the Jenkins `PATH` | Set `PATH` in the systemd unit (step 1) |
| `gcloud: command not found` | gcloud was installed for one user | Install it with apt (step 1) |
| `UNAUTHORIZED` or `DENIED` from `ghcr.io` | Missing, expired or under-scoped GitHub token | Renew the token and update `ghcr-credentials` |
| `UNAUTHORIZED` only while signing | cosign cannot find the registry login | Keep `--authfile` in the push stage |
| `Invalid account type for --include-email` | That flag does not work with a service account key | Remove the flag |
| Signing stops and prints a URL | cosign is waiting for a browser login | Check that `--identity-token` is not empty and `--yes` is set |
| Signing fails posting to `rekor.sigstore.dev` | Network problem or Sigstore outage | Check connectivity and the [Sigstore status page](https://status.sigstore.dev), then rebuild |
| `default OCI runtime "runc" not found` | Podman has no container runtime | Install `runc` or `crun` |
| `Failed verifying lock file` | `pom.xml` or a dependency changed | If the change is expected, [regenerate the lockfile](../README.md#build-locally). If not, investigate it. |
