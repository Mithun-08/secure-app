# secure-app

A proof of concept for a secure software supply chain. A Jenkins pipeline builds a small Java app, packages it as a container image, pushes it to GitHub Container Registry (GHCR), and signs it with [cosign](https://github.com/sigstore/cosign) without a long-lived signing key.

The app only prints a greeting. The pipeline is the point: anyone with access to the image can check that this pipeline signed it and that it has not changed since.

## How it works

```mermaid
flowchart TD
    A[GitHub repo] --> B[Jenkins]
    B --> C["Maven: check lockfile, compile, test"]
    C --> D["Podman: build image"]
    D --> E["GHCR: push image"]
    E --> F["cosign: sign image"]
    G["Google service account"] -- "short-lived identity token" --> F
    F <-- "short-lived certificate" --> H["Fulcio"]
    F -- "signing record" --> I["Rekor public log"]
    F -- "signature" --> E
```

| Protection | Tool | What it catches |
|---|---|---|
| Dependency integrity | [maven-lockfile](https://github.com/chains-project/maven-lockfile) | A dependency whose version, or checksum published by the Maven repository, differs from `lockfile.json`. The build fails. |
| Image signing | cosign and Fulcio | An image that was changed, or signed by someone other than the pipeline, when the signature is verified. |
| Public audit trail | Rekor | Signing events that would otherwise go unnoticed. Entries are append-only. |
| Least privilege | `Containerfile` | The app runs as a non-root user. |

The lockfile check is not a vulnerability scan. It detects changed dependencies, not known CVEs.

## Pipeline stages

Defined in the [`Jenkinsfile`](Jenkinsfile):

1. **Load Config**: reads settings from Jenkins global environment variables.
2. **Build & Test**: runs `mvn clean test package`, which validates the lockfile first.
3. **Build Image**: builds `<registry>/<image>:<build number>` with Podman.
4. **Push Image**: logs in to GHCR and pushes the image.
5. **Sign Image (Keyless)**: gets a Google identity token and signs the image with cosign.

## Repository layout

| Path | Purpose |
|---|---|
| `src/` | Java app and its unit test |
| `pom.xml` | Maven build, including the lockfile check |
| `lockfile.json` | Locked dependency versions and checksums |
| `Containerfile` | Image definition (Alpine, Java 17, non-root) |
| `Jenkinsfile` | Pipeline |
| `deployment.yaml` | Kubernetes manifest from the earlier K3s stage; the pipeline does not use it now |
| `docs/` | Project explanation, setup and verification guides |

## Build locally

Requires JDK 17 or later, Maven and Podman.

```bash
mvn clean test package
podman build -t secure-app:local .
podman run --rm secure-app:local
```

It prints `Hello World! Secure Pipeline Verified.` and keeps running until you stop it.

After changing anything in `pom.xml`, regenerate the lockfile, review the diff and commit both files. Otherwise the build fails.

```bash
mvn io.github.chains-project:maven-lockfile:5.7.0:generate
```

## Documentation

- [The project explained](docs/project-explained.md): every tool and term, the full flow, what it prevents, alternatives and gaps
- [Setup guide](docs/setup.md): tools, Google service account, Jenkins configuration and troubleshooting
- [Verification guide](docs/verification.md): checking a signature, and showing that the wrong signer is rejected

## Status and known limitations

The last pipeline run was build 25 on 2 July 2026. It completed all stages, including signing.

- **Signatures are not enforced.** The pipeline signs images but does not verify them, and nothing blocks an unsigned image from being deployed. Earlier versions had [verify and K3s deploy stages](https://github.com/Mithun-08/secure-app/blob/cdcf621/Jenkinsfile), removed to focus on signing.
- **The identity token appears in the build log.** Jenkins echoes shell commands, including the token. It is short-lived, but access to live logs should be restricted until this is fixed.
- **Images are signed by tag.** Signing by digest is safer, because a tag can be moved between push and signing.
- **Cached dependencies are not checked.** The lockfile check does not notice a tampered JAR in the local Maven cache.
- **Maven plugins are not locked.** Only project dependencies are. The `includeBuildPlugins` setting in `pom.xml` has no effect.
- **One long-lived credential remains.** There is no permanent signing key, but Jenkins stores a Google service account key to obtain identity tokens.
- **The published image is private.** Pulling or verifying it requires GHCR access.

See [the full list of gaps and fixes](docs/project-explained.md#the-gaps).
