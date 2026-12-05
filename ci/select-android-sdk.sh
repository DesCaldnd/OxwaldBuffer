#!/usr/bin/env bash
set -euo pipefail

sdk=${OXWALD_ANDROID_SDK:-${ANDROID_HOME:-}}

complete_android_sdk() {
  local api package revision tool
  [[ $sdk == /* && $sdk != *$'\n'* && $sdk != *$'\r'* && -d $sdk ]] || return 1
  for api in 33 34 35 36; do
    [[ -s $sdk/platforms/android-$api/android.jar && -r $sdk/platforms/android-$api/android.jar ]] || return 1
    grep -qsx "AndroidVersion.ApiLevel=$api" "$sdk/platforms/android-$api/source.properties" || return 1
  done
  for package in build-tools/36.0.0 ndk/28.2.13676358 cmake/3.22.1; do
    revision=$(sed -n 's/^Pkg\.Revision[[:space:]]*=[[:space:]]*//p' \
      "$sdk/$package/source.properties" | sed 's/[[:space:]]*$//') || return 1
    [[ $revision == "${package##*/}" ]] || return 1
  done
  [[ -s $sdk/licenses/android-sdk-license ]] || return 1
  for tool in platform-tools/adb build-tools/36.0.0/{aapt2,apksigner,zipalign} \
    ndk/28.2.13676358/ndk-build cmake/3.22.1/bin/{cmake,ninja}; do
    [[ -f $sdk/$tool && -x $sdk/$tool ]] || return 1
  done
}

if [[ $RUNNER_ENVIRONMENT == self-hosted ]]; then
  if [[ $sdk != /opt/oxwald-android-sdk ]] ||
    ! mount_options=$(findmnt --noheadings --raw --output OPTIONS --target "$sdk") ||
    [[ ,$mount_options, != *,ro,* ]]; then
    echo '::error::The isolated Android runner requires the read-only SDK mount.'
    exit 1
  fi
fi

if complete_android_sdk; then
  printf 'ANDROID_HOME=%s\nANDROID_SDK_ROOT=%s\n' "$sdk" "$sdk" >> "$GITHUB_ENV"
  printf '%s\n' "$sdk/platform-tools" "$sdk/build-tools/36.0.0" >> "$GITHUB_PATH"
  echo 'available=true' >> "$GITHUB_OUTPUT"
  echo 'Using the installed Android SDK for API 33–36 and NDK 28.2.13676358.'
elif [[ $RUNNER_ENVIRONMENT == self-hosted ]]; then
  echo '::error::The shared Android SDK is missing a required platform, build tool, NDK, or CMake package.'
  exit 1
else
  echo 'available=false' >> "$GITHUB_OUTPUT"
fi
