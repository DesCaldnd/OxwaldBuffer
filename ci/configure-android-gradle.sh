#!/usr/bin/env bash
set -euo pipefail

cat >> android/gradle.properties <<'EOF'
org.gradle.jvmargs=-Xmx3G -XX:MaxMetaspaceSize=1G
kotlin.daemon.jvmargs=-Xmx1536m
org.gradle.workers.max=2
EOF
