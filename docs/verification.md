# Verification guide

Verification needs cosign and read access to the image. It does not need Jenkins, Google Cloud or the service account key.

If the image is private, log in first with a GitHub token that has `read:packages`:

```bash
cosign login ghcr.io -u <GITHUB_USER>
```

## Verify an image

```bash
IMAGE=ghcr.io/<OWNER>/hello-java:<BUILD_NUMBER>
SIGNER=<SA_NAME>@<PROJECT_ID>.iam.gserviceaccount.com

cosign verify \
  --certificate-identity="$SIGNER" \
  --certificate-oidc-issuer=https://accounts.google.com \
  "$IMAGE"
```

Successful output looks like this:

```text
Verification for ghcr.io/<OWNER>/hello-java:14 --
The following checks were performed on each of these signatures:
  - The cosign claims were validated
  - Existence of the claims in the transparency log was verified offline
  - The code-signing certificate was verified using trusted certificate authority certificates
```

This confirms that:

- the signature is valid for the image's current content;
- the expected service account made it;
- the signing event has a valid transparency log proof.

It does not mean the image is free of vulnerabilities. It shows where the image came from and that it is unchanged.

## Show that the signer matters

A valid signature is not enough. It must come from the expected signer. These three cases use the `SIGNER` variable from above.

| Case | Image | Expected result |
|---|---|---|
| 1 | Not signed | Fails: `no signatures found` |
| 2 | Signed by a different account | Fails: `no matching CertificateIdentity found` |
| 3 | Signed by the pipeline | Passes |

For cases 1 and 3, run the verify command above against an unsigned image and a pipeline-signed image.

For case 2, sign an unsigned test image with a personal account:

```bash
TEST_IMAGE=ghcr.io/<OWNER>/hello-java:<UNSIGNED_TAG>
cosign sign "$TEST_IMAGE"   # opens a browser login
```

> This permanently publishes the email address of the account you use in the Rekor log.

Verifying `TEST_IMAGE` against `SIGNER` now fails. Accepting any signer passes, which shows that the signature itself is valid:

```bash
cosign verify \
  --certificate-identity-regexp='.*' \
  --certificate-oidc-issuer-regexp='.*' \
  "$TEST_IMAGE"
```

Use the `.*` patterns only for this demonstration. They accept a signature from anyone.

## Look up signing events in Rekor

Search for the service account email at [search.sigstore.dev](https://search.sigstore.dev). Each result is a signing event, with its time and certificate.

This is useful for spotting signatures you did not expect. To check a particular image, use `cosign verify`, which compares the image digest for you.

## Digests and tags

A signature belongs to an image digest (`sha256:...`), not a tag. If a tag is moved to different content, verification fails unless that content was signed too.

When comparing digests, use the one stored in the registry. The digest shown by `podman images` on the build machine can differ, because layers may be compressed again during the push.
