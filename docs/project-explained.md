# The project explained

A refresher on this project: what each tool is, how the pipeline works, what it protects against, and where it falls short. It assumes basic Git and Linux knowledge. Written December 2026.

- [The short version](#the-short-version)
- [The problem](#the-problem)
- [The tools](#the-tools)
- [The pipeline, step by step](#the-pipeline-step-by-step)
- [What it prevents](#what-it-prevents)
- [How good is it?](#how-good-is-it)
- [Why these tools, and the alternatives](#why-these-tools-and-the-alternatives)
- [The gaps](#the-gaps)
- [Quick reference](#quick-reference)

## The short version

Jenkins takes the source code, tests it, packs it into a container image, uploads the image, and signs it. The signature lets anyone with access to the image answer two questions:

1. Did our pipeline sign this?
2. Has it changed since?

The signing key exists only for a moment, so there is no signing key to steal. A public log records every signature.

**The main weakness:** the pipeline creates signatures, but nothing currently checks them before an image is used.

## The problem

A **software supply chain** is everything that goes into the software you run: your code, other people's libraries, build tools, the build server and the registry. An attacker can target any of these instead of the finished app.

Two well-known examples:

- **SolarWinds (2020):** attackers got into the build system and added malicious code to official, properly signed updates.
- **Log4Shell (2021):** a serious flaw in Log4j, a very widely used Java library, exposed huge numbers of applications.

This project tackles one part of the problem: proving where an image came from and that it is intact. It would not have stopped either of those incidents by itself, for reasons explained [below](#what-it-does-not-prevent).

## The tools

### Building the app

**Maven** is Java's standard build tool. It downloads libraries, compiles the code, runs the tests and packages the result. `pom.xml` is its configuration file. Maven works in ordered phases, so asking for `package` also runs `validate`, `compile` and `test` first.

**JAR** (Java Archive) is a ZIP file of compiled Java code. This project's is `secure-hello-world-1.0-SNAPSHOT.jar`.

**Spring** is a popular Java framework, and Spring Boot packages an app as a self-contained "fat" JAR with all its libraries inside. **This project does not use Spring.** An old comment in the `Containerfile` said it did. The app is plain Java in an ordinary JAR, and it needs no libraries at runtime.

**maven-lockfile** is a Maven plugin that records the exact version and SHA-256 checksum of each dependency in `lockfile.json`. A **checksum** is a fingerprint: change one byte of a file and the fingerprint changes. The build stops if the current dependency information does not match the lockfile.

### Packaging and storing it

**Container image**: a package holding the app and everything it needs to run, here Alpine Linux and Java 17. A running copy is a **container**.

**Podman** builds and runs images. It does the same job as Docker, but needs no central background service. `Containerfile` is its equivalent of a `Dockerfile`.

**Registry**: a server that stores images. **GHCR** (GitHub Container Registry, `ghcr.io`) is GitHub's.

**Tag and digest**: two ways to name an image. This difference matters a lot here.

| | Example | Can it point to different content later? |
|---|---|---|
| Tag | `hello-java:25` | Yes. It is a movable label. |
| Digest | `hello-java@sha256:cb55...` | No. It is the fingerprint of the content. |

### Running the pipeline

**CI/CD** (continuous integration and delivery) means automatically building, testing and releasing code.

**Jenkins** is a self-hosted CI/CD server. It runs the steps in the `Jenkinsfile` and stores the credentials they need.

**Groovy** is a programming language that runs on the Java platform. Jenkins itself is mostly written in Java, but a `Jenkinsfile` is written in a Groovy-based language. That is why the file has blocks such as `stage('Build Image') { ... }`. The text inside `sh "..."` is ordinary shell script.

### Signing

**Digital signature**: made with a private key and checked with the matching public key. It proves who signed something and that it has not changed.

**Sigstore** is an open-source project that makes signing easier. This pipeline uses three parts of it:

| Part | Role | Compare it to |
|---|---|---|
| **cosign** | Command-line tool that signs and verifies images | The pen |
| **Fulcio** | Certificate authority. Checks who you are and issues a certificate valid for about 10 minutes | The passport office |
| **Rekor** | Public log of signing events. Entries can be added but not quietly changed or removed | The notary's logbook |

**OIDC** (OpenID Connect) is the standard behind "Sign in with Google". An identity provider issues a short-lived token saying who you are. Here, Google vouches for Jenkins.

**Google service account**: an account for a machine instead of a person. Jenkins uses one because it cannot log in through a browser.

**Keyless signing** has a slightly misleading name. There is a key, but it is created for one signature and then thrown away. What you trust is the identity, not a stored key.

*How can a signature outlive a 10-minute certificate?* The log's timestamp shows that the signature was made while the certificate was valid.

### Running the app

**Kubernetes** runs and manages containers across machines. **K3s** is a lightweight version suited to small servers and home labs. An earlier version of this pipeline deployed to K3s. The current one does not, but `deployment.yaml` remains from that time.

## The pipeline, step by step

```mermaid
sequenceDiagram
    participant J as Jenkins
    participant R as GHCR
    participant G as Google
    participant F as Fulcio
    participant L as Rekor
    J->>J: Check lockfile, compile, test
    J->>J: Build image
    J->>R: Push image
    J->>G: Authenticate as service account
    G-->>J: Short-lived identity token
    J->>J: Create temporary key pair
    J->>F: Token and public key
    F-->>J: Short-lived certificate
    J->>J: Sign the image digest
    J->>L: Record the signing event
    J->>R: Store the signature
    J->>J: Discard the key
```

1. **Someone starts the build.** They click *Build Now*, and Jenkins downloads the code from GitHub. Pushing code does not start it.
2. **Load Config.** Jenkins reads settings such as the registry and image name from its global environment variables.
3. **Build & Test.** `mvn clean test package` checks the lockfile, compiles the code, runs the one unit test and creates the JAR. Any failure stops the pipeline.
4. **Build Image.** Podman puts the JAR on top of Alpine Linux and Java. The app is set to run as a non-root user, which limits the damage if it is compromised.
5. **Push Image.** Podman logs in and uploads the image, tagged with the build number. The login is saved where cosign can find it.
6. **Sign Image (Keyless).** Jenkins gets a Google token and hands it to cosign, which does everything from "Create temporary key pair" onwards in the diagram.

Verification happens separately, when someone runs `cosign verify`. It checks that the signature is valid, that it came from the expected service account, and that the log proof is sound. See the [verification guide](verification.md).

### How the design evolved

| Version | Signing | Registry | Verify and deploy |
|---|---|---|---|
| First (20 June 2026) | Long-lived GPG key | Local | Deploy to K3s |
| Second (21 June) | Keyless cosign | GHCR | Verify, then deploy to K3s |
| Current (30 June onwards) | Keyless cosign | GHCR | Neither |

## What it prevents

Signature protections only work **if someone verifies the signature**.

| Threat | Protected? | Why |
|---|---|---|
| Image altered in the registry | Yes, if verified | The digest no longer matches a signed one |
| Tag moved to an unsigned image | Yes, if verified | The new content has no valid signature |
| Attacker signs with their own account | Yes, if verified | The signer's identity is wrong |
| Theft of a long-lived signing key | Yes | No such key exists, though the Google key is still a target |
| Secret misuse of the signing identity | Partly | Rekor records it, but nobody is watching the log |
| Dependency version changed without review | Yes | The build fails |
| Repository serves a different checksum for a locked version | Yes | The build fails |
| Tampered file in the build machine's Maven cache | **No** | See [gap 4](#the-gaps) |

### What it does not prevent

- **Malicious source code.** The pipeline will build and sign whatever is on `main`.
- **A compromised Jenkins server.** An attacker there can have malicious images signed with the real identity. This is the SolarWinds scenario.
- **Known vulnerabilities.** Nothing scans the app, Java or Alpine. A signed image can still be full of holes. This is the Log4Shell scenario.
- **Running an unsigned image.** Nothing blocks it.

A signature says "this came from us, unchanged". It does not say "this is safe".

## How good is it?

**A strong proof of concept, but not ready for production.**

| Area | Rating | Reason |
|---|---|---|
| Signing method | Strong | Uses a widely adopted, modern approach with no stored signing key |
| Traceability | Good | Every signature is tied to an identity and publicly logged |
| Dependency control | Limited | Covers four test-only libraries, not Maven plugins, Alpine packages or cached files |
| Secret handling | Weak | Permanent Google key, and tokens visible in logs |
| Enforcement | Missing | Nothing requires a valid signature |
| Vulnerability detection | Missing | No scanning |

These ratings are a judgement, not a formal audit. Signing is the hard part to understand and set up, and it works. Most of what is missing can be added around it.

A useful yardstick is **SLSA** ("salsa"), a framework for rating build security. It relies on **provenance**: a signed record of which source, builder and steps produced an artifact. This pipeline signs the image but creates no provenance, so it should not claim a SLSA build level.

## Why these tools, and the alternatives

The tools were chosen to meet a company requirement. The "why it fits" column explains what each one does well here, and the alternatives are for anyone free to choose differently.

| Choice | Why it fits | Main alternatives | When the alternative is better |
|---|---|---|---|
| **Keyless cosign** | No signing key to protect; public audit trail | cosign with a key in a cloud KMS; Notation (Notary Project); GPG | You cannot depend on public services or reveal identities in a public log, or you already run your own certificate system |
| **Public Sigstore** | Free, nothing to host | Self-hosted Sigstore | Signing activity must stay private |
| **Google service account** | Fulcio already trusts Google, and it works without a browser | Workload Identity Federation; GitHub Actions' built-in identity | Almost always, because both avoid a permanent key |
| **Jenkins** | Self-hosted, flexible, common in companies | GitHub Actions; GitLab CI; Tekton with Tekton Chains | The code is already on GitHub or GitLab and you do not want to run a server |
| **maven-lockfile** | Maven has no built-in lockfile | Gradle dependency verification; Maven Enforcer for version rules | You are free to choose Gradle for a new project |
| **GHCR** | Sits beside the code and stores cosign signatures | Harbor; Docker Hub; cloud registries such as ECR | You need self-hosting, built-in scanning or fine-grained policy |
| **Podman** | No central service; can run without root | Docker; Buildah | Your tooling depends on Docker |
| **K3s** (earlier) | Real Kubernetes on one small machine | Full Kubernetes; a managed service; plain Podman | You need scale, or do not need Kubernetes at all |

### Is there a better option overall?

**For this repository alone, yes: GitHub Actions.** The code and registry are already on GitHub. Each workflow run gets its own short-lived identity that Fulcio accepts, so the Google account and its permanent key would disappear. GitHub can also generate signed provenance. There would be no Jenkins server to maintain.

**For a company already using Jenkins, this design is sensible.** It adds modern signing without replacing the build system. The best improvement is to keep cosign and remove the permanent Google key.

Scanners such as **Trivy**, **Grype** and **OWASP Dependency-Check** are not alternatives to signing. They find known vulnerabilities, which is a different job. A complete pipeline needs both.

## The gaps

Roughly in order of importance.

| # | Gap | Why it matters | Fix |
|---|---|---|---|
| 1 | Signatures are never checked | An unsigned or altered image can still be used | Restore the verify stage, then enforce it in the cluster with Kyverno or Sigstore Policy Controller |
| 2 | The Google token is printed in the build log | Anyone reading a live log could sign as Jenkins until it expires | Add `set +x` and pass the token without showing it |
| 3 | The Google key is permanent, and gcloud keeps a copy in the Jenkins user's home folder | Stealing it allows signing as Jenkins | Use Workload Identity Federation; until then, revoke the gcloud login after each build and rotate the key |
| 4 | The lockfile check does not inspect cached files | It compares checksums published by the Maven repository. In a test, a tampered JAR in the local cache still passed. | Set `checksumMode` to `local` in `pom.xml` and regenerate the lockfile. In the same test, this caught the tampered file. |
| 5 | No vulnerability scanning | Known flaws go unnoticed | Add Trivy or Grype and fail on serious findings |
| 6 | Outdated, unpinned base image | `alpine:3.19` stopped receiving support on 1 November 2025, and its tag can change | Move to a supported version, pinned by digest |
| 7 | Images are signed by tag | The tag could move between push and signing | Capture the digest when pushing and sign that |
| 8 | Maven plugins are not locked | Plugins run code during the build | Find out why `includeBuildPlugins` has no effect |
| 9 | Builds run directly on the Jenkins server | A malicious build could reach Jenkins' files and secrets | Use separate, disposable build agents |
| 10 | `main` is not protected | Unreviewed code can be built and signed | Require pull requests and reviews |
| 11 | No SBOM or provenance | You cannot easily list an image's contents or prove which commit built it | Generate an SBOM with Syft and attach both with `cosign attest` |
| 12 | Nobody monitors Rekor | Misuse of the identity would be recorded but not noticed | Set up alerts for the signing identity |
| 13 | The GHCR login stays on disk | It is stored in `~/.docker/config.json` without encryption | Use a temporary file and delete it after the build |
| 14 | Signing depends on outside services | Builds fail if Google or Sigstore is unreachable; this happened several times | Add retries, or host Sigstore yourself |

An **SBOM** (software bill of materials) is an ingredients list for software.

Fixing 1, 2 and 7 needs only small `Jenkinsfile` changes and closes the most obvious holes in the signing process.

## Quick reference

| Term | Meaning |
|---|---|
| Artifact | Any file a build produces, such as a JAR or image |
| Attestation | A signed statement about an artifact, such as how it was built |
| CVE | A public ID for a known vulnerability |
| Digest | Fingerprint of an image's exact content |
| Fulcio | Sigstore's certificate authority |
| GHCR | GitHub's image registry |
| Groovy | Language that `Jenkinsfile` syntax is based on |
| K3s | Lightweight Kubernetes |
| Keyless signing | Signing with a temporary key tied to a verified identity |
| KMS | Key management service, which stores keys securely |
| OIDC | Standard for proving identity with short-lived tokens |
| Provenance | Signed record of how and from what something was built |
| Rekor | Sigstore's public signing log |
| SBOM | List of the components inside a piece of software |
| SLSA | Framework for rating build security |
| Tag | Movable label for an image |
| Workload Identity Federation | Lets a system use Google Cloud without a stored key |
