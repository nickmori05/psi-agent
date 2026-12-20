#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export CLOUDSDK_CONFIG="${CLOUDSDK_CONFIG:-$ROOT/.gcp}"
gcloud secrets list --project="${PSI_PROJECT:-your-gcp-project}" --filter='name:psi-' --format='value(name)'
