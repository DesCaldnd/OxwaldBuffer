#!/usr/bin/env bash
# Registers the runner once (registration token from /run/secrets/runner-token,
# valid 1 h) and keeps its identity in /runner-state, so restarts don't need a
# new token. Then runs jobs forever.
set -euo pipefail
cd /home/runner
mkdir -p "${TMPDIR:-/tmp}"
FILES=(.runner .credentials .credentials_rsaparams)
if [[ -f /runner-state/.runner ]]; then
  for f in "${FILES[@]}"; do cp "/runner-state/$f" "./$f"; done
else
  TOKEN="$(tr -d '[:space:]' < /run/secrets/runner-token)"
  ./config.sh --unattended --replace \
    --url "${REPO_URL:?}" --token "$TOKEN" \
    --name "${RUNNER_NAME:-buffer-ci}" --labels "${RUNNER_LABELS:-buffer}" \
    --work /runner/_work
  for f in "${FILES[@]}"; do cp "./$f" "/runner-state/$f"; done
  chmod 0600 /runner-state/.credentials /runner-state/.credentials_rsaparams
fi
exec ./run.sh
