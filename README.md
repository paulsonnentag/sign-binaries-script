# sign-binaries.sh

Authenticode-signs Windows binaries (`.exe` / `.dll`) using a key stored in **Google Cloud KMS** and a code-signing certificate. Signing is performed by [jsign](https://ebourg.github.io/jsign/), which embeds the signature directly into the PE binary — no separate `.sig` file is produced.

## Prerequisites

| Tool | Purpose |
|------|---------|
| [`gcloud` CLI](https://cloud.google.com/sdk/docs/install) | Authentication and KMS access |
| [`jsign`](https://ebourg.github.io/jsign/) | Authenticode signing (`brew install jsign`) |

You must be authenticated with a principal that has the **Cloud KMS CryptoKey Signer** role (`roles/cloudkms.signerVerifier`) on the key being used. The script will automatically prompt for `gcloud auth login` if no active account is found.

## Usage

```
sign-binaries.sh [OPTIONS] --patchwork-dir <DIR> [--exe <FILE>]
```

### Required options

| Flag | Env var | Description |
|------|---------|-------------|
| `--patchwork-dir DIR` | `PATCHWORK_DIR` | Root of the patchwork plugin folder — all `.exe`/`.dll` files under `windows/` subdirectories will be signed |
| `--cert FILE` | `SIGN_CERT` | Code-signing certificate `.cer` file |
| `-p`, `--project ID` | `KMS_PROJECT` | GCP project ID (default: `beckett-godot`) |
| `-r`, `--keyring NAME` | `KMS_KEYRING` | KMS key ring name (default: `globalsign`) |
| `-k`, `--key NAME` | `KMS_KEY` | KMS key name (default: `globalsign`) |

### Optional flags

| Flag | Env var | Default | Description |
|------|---------|---------|-------------|
| `--exe FILE` | — | — | Extra Windows binary to sign (e.g. a Godot `.exe`) |
| `-l`, `--location LOC` | `KMS_LOCATION` | `global` | KMS location |
| `-v`, `--version N` | `KMS_KEY_VERSION` | `1` | Key version number |
| `--tsaurl URL` | — | GlobalSign RFC 3161 server | Timestamp server URL |
| `--overwrite` | — | off | Re-sign already-signed binaries |
| `-q`, `--quiet` | — | off | Suppress progress messages |
| `-h`, `--help` | — | — | Print help |

## Example

```bash
sign-binaries.sh \
  --patchwork-dir ./patchwork \
  --exe ./godot.windows.editor.x86_64.exe \
  --cert ./OS20251031421485.cer
```

### Using environment variables (good for CI)

```bash
export KMS_PROJECT=beckett-godot
export KMS_KEYRING=globalsign
export KMS_KEY=globalsign
export PATCHWORK_DIR=./patchwork
export SIGN_CERT=./OS20251031421485.cer

sign-binaries.sh --exe ./godot.windows.editor.x86_64.exe
```

## Output

Signatures are embedded directly into each binary. Already-signed binaries are skipped unless `--overwrite` is passed.

Exit code is `0` when all files are signed successfully, `1` if any signing step fails.

## Verifying a signature

```bash
jsign --verify path/to/binary.exe
```
