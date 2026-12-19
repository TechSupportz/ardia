#!/usr/bin/env bash
# Runs the phone's pod install for CI, retried, and keeps the React Native tarballs it used where main caches them.
#
#   scripts/ci/pod-install.sh [ios dir]               pod install in ios dir (default apps/phone/ios)
#   scripts/ci/pod-install.sh --cache-key [ios dir]   the cache key for ~/Library/Caches/ReactNative
#   scripts/ci/pod-install.sh -h                      this text
#
# Blacksmith's macOS egress drops a connection now and then (cdn.cocoapods.org or repo.reactnative.dev timing out), so
# pod install is tried three times, 5 and 15 seconds apart. React Native downloads its core, dependency and Hermes
# tarballs into ~/Library/Caches/ReactNative only on a miss, and skips the download when Pods already has them, so
# afterwards each tarball in Pods/*-artifacts is copied there too, whole or not at all: a copy that fails fails the
# step, so main never saves a half-filled cache. The cache key names the React Native and Hermes versions Podfile.lock
# pins, so it changes only when those tarballs do. Every workflow runs pod install through this script;
# scripts/ci/pod-install.test.mjs fails on a bare `pod install` anywhere in .github.
#
# React Native fetches with plain curl, which reads $CURL_HOME/.curlrc. On Blacksmith every dead repo.reactnative.dev
# address held a connect for 75 seconds, so pod install runs with a temporary CURL_HOME (gone when this exits) whose
# .curlrc keeps any existing one and adds a 15-second connect timeout and 4 retries 2 seconds apart on any error,
# plus ipv4 when a 5-second IPv4 probe of repo.reactnative.dev answers, so a host with only IPv6 still works.
#
# When React Native's probe for its prebuilt core, dependencies or Hermes still can't connect, pod install quietly
# builds them from source, exits 0 and rewrites Podfile.lock. A run whose output shows that fallback counts as failed:
# the committed Podfile.lock is put back, Pods/Local Podspecs is cleared so CocoaPods evaluates the React Native and
# Hermes podspecs again instead of reusing the source-build ones it cached, and pod install is tried again. Three
# fallbacks fail the step naming the network instead of leaving a changed lockfile to blame the pull request.
set -uo pipefail
case "${1:-}" in -h | --help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;; esac

key_only=false
if [ "${1:-}" = --cache-key ]; then
  key_only=true
  shift
fi
ios=${1:-apps/phone/ios}

if [ "$key_only" = true ]; then
  pins=$(grep -E '^  - (hermes-engine|React-Core-prebuilt|ReactNativeDependencies) \([0-9]' "$ios/Podfile.lock" | sort -u)
  if [ -z "$pins" ]; then
    echo "pod-install: $ios/Podfile.lock pins no hermes-engine, React-Core-prebuilt or ReactNativeDependencies version" >&2
    exit 1
  fi
  echo "react-native-artifacts-v1-$(printf '%s\n' "$pins" | git hash-object --stdin | cut -c1-16)"
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl_home="$work/curl-home"
mkdir "$curl_home"
lock="$ios/Podfile.lock"
if [ -f "$lock" ] && ! cp "$lock" "$work/Podfile.lock"; then
  echo "pod-install: couldn't back up $lock" >&2
  exit 1
fi
fallback='No prebuilt artifacts found, reverting to building from source|\[Hermes\] Using the latest commit from'
existing_curlrc="${CURL_HOME:-$HOME}/.curlrc"
{
  if [ -f "$existing_curlrc" ]; then
    cat "$existing_curlrc"
    printf '\n'
  fi
  printf '%s\n' "connect-timeout = 15" "retry = 4" "retry-delay = 2" "retry-all-errors"
  if curl -q -4 -fsSI --connect-timeout 5 --max-time 8 https://repo.reactnative.dev/ >/dev/null 2>&1; then
    echo "ipv4"
  fi
} > "$curl_home/.curlrc"

for attempt in 1 2 3; do
  if (cd "$ios" && CURL_HOME="$curl_home" LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 pod install) 2>&1 | tee "$work/output"; then
    grep -Eq "$fallback" "$work/output" || break
    [ -f "$work/Podfile.lock" ] && cp "$work/Podfile.lock" "$lock"
    rm -rf "$ios/Pods/Local Podspecs"
    echo "pod-install: React Native couldn't reach its prebuilt artifacts and fell back to building from source; put back the committed Podfile.lock" >&2
    if [ "$attempt" = 3 ]; then
      echo "pod-install: React Native fell back to building from source 3 times in $ios: the network to repo.reactnative.dev or Maven failed, not the lockfile" >&2
      exit 1
    fi
  elif [ "$attempt" = 3 ]; then
    echo "pod-install: pod install failed 3 times in $ios" >&2
    exit 1
  fi
  delay=$((attempt == 1 ? 5 : 15))
  echo "pod-install: attempt $attempt failed; trying again in ${delay}s" >&2
  sleep "$delay"
done

shared="$HOME/Library/Caches/ReactNative"
if ! mkdir -p "$shared"; then
  echo "pod-install: couldn't make $shared" >&2
  exit 1
fi
for tarball in "$ios"/Pods/*-artifacts/*.tar.gz; do
  name=$(basename "$tarball")
  [ -f "$tarball" ] && [ ! -e "$shared/$name" ] || continue
  if ! { cp "$tarball" "$shared/$name.partial" && mv "$shared/$name.partial" "$shared/$name"; }; then
    rm -f "$shared/$name.partial"
    echo "pod-install: couldn't copy $name into $shared" >&2
    exit 1
  fi
done
exit 0
