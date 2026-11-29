#!/bin/sh
# Healthcheck of PHP-FPM: asks the ping page of the pool over FastCGI.
# Installed as /usr/local/bin/php-fpm-healthcheck; used by the healthcheck of
# each site's Compose file. Exits 0 when FPM answers "pong".
set -eu

response=$(SCRIPT_NAME=/ping SCRIPT_FILENAME=/ping REQUEST_METHOD=GET \
  cgi-fcgi -bind -connect 127.0.0.1:9000)

case $response in
  *pong*) exit 0 ;;
esac
echo "php-fpm-healthcheck: unexpected answer from PHP-FPM" >&2
exit 1
