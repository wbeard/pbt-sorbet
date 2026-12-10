#!/bin/sh
# Release verify: install exactly VERSION from rubygems.org and run smoke.rb against the installed gem (no repo lib, no bundler).
# Usage: examples/verify.sh VERSION   (env VERIFY_TRIES / VERIFY_SLEEP override the 10 x 30 s index-lag retries)
set -eu
version=${1:?usage: verify.sh VERSION}
tries=${VERIFY_TRIES:-10}
sleep_s=${VERIFY_SLEEP:-30}
src=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d)
cp -R "$src/." "$scratch/"
cd "$scratch"
n=1
until gem install pbt-sorbet -v "$version" --no-document; do
  [ "$n" -lt "$tries" ] || { echo "pbt-sorbet $version not installable after $tries tries" >&2; exit 1; }
  n=$((n + 1))
  sleep "$sleep_s"
done
# The installed spec must be exactly the requested version (betas: PbtSorbet::VERSION stays the base version).
ruby -e 'v = Gem::Specification.find_by_name("pbt-sorbet", ARGV[0]).version.to_s; abort "installed #{v}, wanted #{ARGV[0]}" unless v == ARGV[0]' "$version"
ruby smoke.rb
