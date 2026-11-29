# syntax=docker/dockerfile:1
# PHP-FPM image for Drupal and Symfony sites, two targets:
#   prod: PHP-FPM with the extensions Drupal and Symfony need; run in production.
#   dev:  prod plus Composer and Xdebug; for workstations and continuous integration.
# The weekly build runs without cache: apt-get upgrade picks up the Debian
# security fixes released between two publications of the official image.
# No code, no secret: each site mounts its code read-only and runs the
# container under its own account (user: in its Compose file); see README.

FROM php:8.5-fpm-trixie AS prod

LABEL org.opencontainers.image.source="https://github.com/Zelenyi/images" \
      org.opencontainers.image.description="PHP-FPM 8.5 for Drupal and Symfony sites"

# Build dependencies are removed once the extensions are compiled; the
# libraries the extensions link to are kept (same method as the official
# drupal image). PHPIZE_DEPS stay installed in the Debian variant of php.
# Kept at runtime: cgi-fcgi (libfcgi-bin) for the healthcheck, mariadb-dump
# (mariadb-client) for database dumps and drush sql:dump.
RUN set -eux; \
    apt-get update; \
    apt-get upgrade -y; \
    apt-get install -y --no-install-recommends libfcgi-bin mariadb-client; \
    savedAptMark="$(apt-mark showmanual)"; \
    apt-get install -y --no-install-recommends \
        libavif-dev \
        libfreetype-dev \
        libicu-dev \
        libjpeg62-turbo-dev \
        libpng-dev \
        libwebp-dev \
        libzip-dev; \
    docker-php-ext-configure gd --with-avif --with-freetype --with-jpeg --with-webp; \
    docker-php-ext-install -j "$(nproc)" gd intl pdo_mysql zip; \
    pecl install apcu; \
    docker-php-ext-enable apcu; \
    rm -rf /tmp/pear; \
    apt-mark auto '.*' > /dev/null; \
    apt-mark manual $savedAptMark; \
    extdir="$(php -r 'echo ini_get("extension_dir");')"; \
    ldd "$extdir"/*.so \
        | awk '/=>/ { so = $(NF-1); if (index(so, "/usr/local/") == 1) { next }; gsub("^/(usr/)?", "", so); printf "*%s\n", so }' \
        | sort -u \
        | xargs -r dpkg-query --search \
        | cut -d: -f1 \
        | sort -u \
        | xargs -rt apt-mark manual; \
    apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false; \
    rm -rf /var/lib/apt/lists/*

RUN cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"
COPY conf/prod.ini "$PHP_INI_DIR/conf.d/zz-1-prod.ini"
COPY conf/fpm-pool.conf /usr/local/etc/php-fpm.d/zz-pool.conf
COPY --chmod=0755 healthcheck.sh /usr/local/bin/php-fpm-healthcheck

# Official Composer image: only its binary is copied into dev below.
FROM composer:2.11 AS composer

FROM prod AS dev

# git and unzip: Composer fetches packages with them.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends git unzip; \
    pecl install xdebug; \
    docker-php-ext-enable xdebug; \
    rm -rf /tmp/pear /var/lib/apt/lists/*

COPY --from=composer /usr/bin/composer /usr/local/bin/composer
RUN cp "$PHP_INI_DIR/php.ini-development" "$PHP_INI_DIR/php.ini"
COPY conf/dev.ini "$PHP_INI_DIR/conf.d/zz-2-dev.ini"

# Xdebug off unless asked (XDEBUG_MODE=debug in the site's compose.yaml or
# docker run -e). Composer's home is writable whatever the user.
ENV XDEBUG_MODE=off \
    COMPOSER_HOME=/tmp/composer
