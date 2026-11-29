#!/bin/sh
# Checks the two images of one PHP version, built locally, before they are
# published: PHP version, extensions, settings, healthcheck under production
# conditions (non-root user, read-only, no capability), and dev
# built on top of prod. Run by the build workflow and by hand.
# Usage: sh tests/check-image.sh <version> [image]   e.g. sh tests/check-image.sh 8.5
set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: $0 <version> [image]" >&2
  exit 2
fi
version=$1
image=${2:-ghcr.io/zelenyi/php}
prod="$image:$version"
dev="$image:$version-dev"
failures=0

check() {
  # check <description> <command...>: runs the command, reports, keeps going.
  description=$1
  shift
  if "$@" >/dev/null 2>&1; then
    echo "ok    $description"
  else
    echo "FAIL  $description"
    failures=$((failures + 1))
  fi
}

run() {
  # run <image> <shell command>: runs it in a throwaway container.
  docker run --rm --entrypoint sh "$1" -c "$2"
}

for tag in "$prod" "$dev"; do
  check "$tag: PHP $version" run "$tag" "php -r 'exit(str_starts_with(PHP_VERSION, \"$version.\") ? 0 : 1);'"
  for ext in apcu gd intl 'Zend OPcache' pdo_mysql zip; do
    check "$tag: extension $ext" run "$tag" "php -m | grep -qx '$ext'"
  done
  check "$tag: gd with AVIF, WebP, JPEG, FreeType" run "$tag" \
    "php -r '\$i = gd_info(); exit(\$i[\"AVIF Support\"] && \$i[\"WebP Support\"] && \$i[\"JPEG Support\"] && \$i[\"FreeType Support\"] ? 0 : 1);'"
  check "$tag: mariadb-dump" run "$tag" "mariadb-dump --version"
  check "$tag: expose_php off" run "$tag" "php -r 'exit(ini_get(\"expose_php\") ? 1 : 0);'"
done

check "$prod: opcache does not check files" run "$prod" "php -r 'exit(ini_get(\"opcache.validate_timestamps\") === \"0\" ? 0 : 1);'"
check "$prod: no Composer" run "$prod" "! command -v composer"
check "$prod: no Xdebug" run "$prod" "! php -m | grep -qx xdebug"

check "$dev: opcache checks files" run "$dev" "php -r 'exit(ini_get(\"opcache.validate_timestamps\") === \"1\" ? 0 : 1);'"
check "$dev: Composer" run "$dev" "composer --version"
check "$dev: Xdebug loaded, off by default" run "$dev" "php -m | grep -qx xdebug && [ \"\$XDEBUG_MODE\" = off ]"
check "$dev: Composer home writable by any user" docker run --rm --user 12345:12345 "$dev" composer config --global github-protocols https

# dev must reuse every layer of prod: same PHP and extensions.
prod_layers=$(docker image inspect --format '{{join .RootFS.Layers " "}}' "$prod")
dev_layers=$(docker image inspect --format '{{join .RootFS.Layers " "}}' "$dev")
check "dev built on top of prod" test "${dev_layers#"$prod_layers"}" != "$dev_layers"

# Healthcheck as in production: own uid, read-only root, no capability.
name="check-php-$version-$$"
docker run -d --name "$name" --user 12345:12345 --read-only --tmpfs /tmp \
  --cap-drop ALL --security-opt no-new-privileges "$prod" >/dev/null
healthy=false
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if docker exec "$name" php-fpm-healthcheck >/dev/null 2>&1; then
    healthy=true
    break
  fi
  sleep 1
done
check "$prod: healthcheck, non-root and read-only" "$healthy"
if [ "$healthy" = false ]; then
  docker logs "$name" 2>&1 | tail -n 20
fi
docker rm -f "$name" >/dev/null

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
echo "all checks passed"
