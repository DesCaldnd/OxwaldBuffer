#!/usr/bin/env bash
set -euo pipefail

image=${1:?expected a server image with its SHA-256 digest}
if [[ ! "$image" =~ ^ghcr\.io/descaldnd/oxwaldbuffer@sha256:[0-9a-f]{64}$ ]]; then
  echo 'Invalid OxwaldBuffer server image reference' >&2
  exit 2
fi

deployment=(kubectl --namespace oxwaldbuffer)
previous=$("${deployment[@]}" get deployment oxwaldbuffer -o 'jsonpath={.spec.template.spec.containers[?(@.name=="server")].image}')
"${deployment[@]}" set image deployment/oxwaldbuffer "server=$image"

for _ in {1..100}; do
  current=$("${deployment[@]}" get deployment oxwaldbuffer -o 'jsonpath={.metadata.generation}:{.status.observedGeneration}:{.status.updatedReplicas}:{.status.readyReplicas}:{.spec.template.spec.containers[?(@.name=="server")].image}')
  IFS=: read -r generation observed updated ready registry digest <<< "$current"
  if [[ "$generation" == "$observed" && "$updated" == 1 && "$ready" == 1 && "$registry:$digest" == "$image" ]]; then
    echo "OxwaldBuffer is ready on $image"
    exit 0
  fi
  sleep 5
done

echo 'OxwaldBuffer rollout did not become ready' >&2
current=$("${deployment[@]}" get deployment oxwaldbuffer -o 'jsonpath={.spec.template.spec.containers[?(@.name=="server")].image}')
if [[ "$current" == "$image" && "$previous" != "$image" && "$previous" =~ ^ghcr\.io/descaldnd/oxwaldbuffer@sha256:[0-9a-f]{64}$ ]]; then
  "${deployment[@]}" set image deployment/oxwaldbuffer "server=$previous"
  echo "Restored the previous deployment image $previous" >&2
fi
exit 1
