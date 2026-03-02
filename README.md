# sign-binaries.sh

Signs one or more binary files using an asymmetric key stored in **Google Cloud KMS**. For each binary a detached signature file (`<binary>.sig`) is written alongside it (or into a chosen output directory).

## Prerequisites

| Tool | Purpose |
|------|---------|
| [`gcloud` CLI](https://cloud.google.com/sdk/docs/install) | Calls the Cloud KMS API |
| `openssl` | Computes the file digest locally before signing |

You must be authenticated with a principal that has the **Cloud KMS CryptoKey Signer** role (`roles/cloudkms.signerVerifier`) on the key version being used.

```bash
gcloud auth login                  # interactive
# or
gcloud auth activate-service-account --key-file=sa-key.json
```

## KMS key requirements

The key must be an **asymmetric signing** key. Supported algorithms include:

- `RSA_SIGN_PKCS1_*` / `RSA_SIGN_PSS_*`
- `EC_SIGN_P256_SHA256` / `EC_SIGN_P384_SHA384`

SHA-256 (the default digest) is compatible with all of these.

## Usage

```
sign-binaries.sh [OPTIONS] <binary> [<binary> ...]
```

### Required options

All of these can also be supplied via environment variables.

| Flag | Env var | Description |
|------|---------|-------------|
| `-p`, `--project PROJECT` | `KMS_PROJECT` | GCP project ID |
| `-l`, `--location LOCATION` | `KMS_LOCATION` | KMS location (e.g. `us-east1`, `global`) |
| `-r`, `--keyring KEYRING` | `KMS_KEYRING` | Key ring name |
| `-k`, `--key KEY` | `KMS_KEY` | Key name |

### Optional flags

| Flag | Env var | Default | Description |
|------|---------|---------|-------------|
| `-v`, `--version N` | `KMS_KEY_VERSION` | `1` | Key version number |
| `-a`, `--algorithm ALG` | `KMS_ALGORITHM` | `sha256` | Digest algorithm: `sha256`, `sha384`, `sha512` |
| `-o`, `--output-dir DIR` | — | next to binary | Directory to write `.sig` files into |
| `--verify` | — | off | Verify each signature immediately after signing |
| `--overwrite` | — | off | Overwrite existing `.sig` files |
| `-q`, `--quiet` | — | off | Suppress progress messages |
| `-h`, `--help` | — | — | Print help |

## Examples

### Sign a single binary

```bash
sign-binaries.sh \
  --project my-project \
  --location us-east1 \
  --keyring release-ring \
  --key release-key \
  dist/myapp
# produces: dist/myapp.sig
```

### Sign everything in `dist/`, verify, write signatures to `./sigs/`

```bash
sign-binaries.sh \
  --project my-project \
  --location us-east1 \
  --keyring release-ring \
  --key release-key \
  --output-dir ./sigs \
  --verify \
  dist/bin/*
```

### Using environment variables (good for CI)

```bash
export KMS_PROJECT=my-project
export KMS_LOCATION=us-east1
export KMS_KEYRING=release-ring
export KMS_KEY=release-key

sign-binaries.sh dist/bin/*
```

## Output

Each successful signing step produces a binary DER-encoded signature file at `<binary>.sig` (or `<output-dir>/<basename>.sig`).

Exit code is `0` when all files are signed successfully, `1` if any file fails.

## Verifying a signature manually

```bash
# Fetch the public key
gcloud kms keys versions get-public-key 1 \
  --project my-project --location us-east1 \
  --keyring release-ring --key release-key \
  --output-file pub.pem

# Verify
openssl dgst -sha256 -verify pub.pem -signature dist/myapp.sig dist/myapp
```
