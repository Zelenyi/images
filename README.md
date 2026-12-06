# Images de conteneur

Image PHP-FPM pour des sites Drupal, Symfony ou en PHP simple, construite chaque semaine et publiée sur GHCR : la même image en production, sur les postes et en intégration continue.

Dépôt public, sans aucun secret ni code de site. Image maintenue pour mes propres sites, sans garantie pour un autre usage.

## Tags

| Tag | Contenu | Usage |
|---|---|---|
| `ghcr.io/zelenyi/php:8.5` | PHP-FPM 8.5 de production | production, un conteneur par site |
| `ghcr.io/zelenyi/php:8.5-dev` | `8.5` + Composer, Xdebug, réglages de développement | postes, intégration continue |
| `8.5-AAAAMMJJ`, `8.5-dev-AAAAMMJJ` | une construction datée, jamais modifiée ensuite (sauf seconde construction le même jour) | retour arrière |

`8.5` et `8.5-dev` sont reconstruits chaque samedi à 22:00 UTC, à chaque fusion sur `main` et à la demande : les tirer chaque semaine suffit pour recevoir les correctifs de PHP et de Debian. `8.5-dev` reprend toutes les couches de `8.5` : PHP et extensions identiques partout.

Une seule architecture : `linux/amd64`.

## Contenu

- **Base** : `php:8.5-fpm-trixie` (Debian 13), `apt-get upgrade` à chaque construction.
- **Extensions ajoutées** : gd (AVIF, WebP, JPEG, FreeType), intl, pdo_mysql, zip, apcu ; OPcache est intégré à PHP 8.5.
- **Outils** : `mariadb` et `mariadb-dump` de Debian (MariaDB 11.8), `php-fpm-healthcheck`.
- **Production** ([`prod.ini`](php/8.5/conf/prod.ini), [`fpm-pool.conf`](php/8.5/conf/fpm-pool.conf)) : `php.ini-production`, `expose_php` coupé, OPcache sans contrôle des fichiers, workers à la demande (`pm = ondemand`, 5 au plus), page `/ping` pour le healthcheck, journal d'accès de FPM coupé.
- **Développement** ([`dev.ini`](php/8.5/conf/dev.ini)) : `php.ini-development`, OPcache qui relit les fichiers modifiés, Composer 2.11, Xdebug coupé par défaut (`XDEBUG_MODE=off`), `COMPOSER_HOME=/tmp/composer`.

## Ce que l'image suppose

- **Rechargement après chaque déploiement** : OPcache ne relit jamais les fichiers en production. Après une mise à jour du code, recharger PHP-FPM (`kill -USR2 1` dans le conteneur, par exemple `docker exec <conteneur> kill -USR2 1`), ce qui vide le cache. Jamais `docker kill --signal USR2` : Docker le compte comme un arrêt manuel, et `restart: unless-stopped` ne relance plus le conteneur au redémarrage suivant.
- **Un compte par site** : l'image ne fixe pas l'utilisateur. Lancer chaque conteneur sous son propre compte (`user:` du fichier Compose), avec `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges` et un `tmpfs` sur `/tmp` (sessions, fichiers temporaires). FPM signale alors deux notices au démarrage (`'user' directive is ignored`), sans conséquence.
- **Un serveur web devant** : il journalise les requêtes (celui de FPM est coupé) et ne transmet à FPM que les fichiers PHP, ce qui garde `/ping` hors d'atteinte.
- **Réglages propres à un site** : monter un fichier `.ini` en lecture seule dans `/usr/local/etc/php/conf.d/`, nommé pour être lu après ceux de l'image (`zz-3-site.ini`).

Healthcheck, dans le fichier Compose d'un site :

```yaml
healthcheck:
  test: ["CMD", "php-fpm-healthcheck"]
  interval: 30s
  timeout: 5s
  retries: 3
```

## Environnement local d'un site

Objectif : `git clone`, puis `docker compose up`, sans autre étape. Modèle de `compose.yaml` à la racine du dépôt du site :

```yaml
# Local environment: same PHP image as production (dev variant), same web
# server and MariaDB versions as production. Development secrets only.
name: <site>

services:
  php:
    image: ghcr.io/zelenyi/php:8.5-dev
    volumes:
      - ./app:/srv/sites/<site>/code   # code folder, same path as in production
    env_file: .env.dev             # development values of the site's secrets
    # environment:
    #   XDEBUG_MODE: debug

  caddy:
    image: caddy:2.11-alpine
    ports:
      - "127.0.0.1:8080:80"
    volumes:
      - ./docker/Caddyfile:/etc/caddy/Caddyfile:ro   # copy of the production rules, on :80
      - ./app:/srv/sites/<site>/code:ro

  mariadb:
    image: mariadb:11.8
    environment:
      MARIADB_DATABASE: <site>
      MARIADB_USER: <site>
      MARIADB_PASSWORD: dev
      MARIADB_ROOT_PASSWORD: dev
    volumes:
      - db:/var/lib/mysql

  # mailpit:
  #   image: axllent/mailpit:<version>
  #   ports: ["127.0.0.1:8025:8025"]

volumes:
  db:
```

Code dans un sous-dossier du dépôt (`app/` ici, nom libre) : il est seul envoyé en production, tandis que la racine garde l'outillage (`compose.yaml`, configuration du serveur web, CI, docs) ; Composer se lance dans ce sous-dossier. Un code à la racine marche aussi (`.` comme source des montages), au prix d'une liste d'exclusions au déploiement.

Le code est monté dans les conteneurs au même chemin qu'en production, quel que soit son dossier sur le poste : les règles du serveur web (racine, réécritures) se recopient de la production sans changer de chemin ; seule l'adresse du site diffère (`:80` au lieu du domaine). Le dépôt du site garde cette copie, à tenir en accord avec la production. Versions du serveur web et de MariaDB alignées sur la production, suivies par Dependabot dans le dépôt du site.

Sous Windows, projet dans WSL2 : Docker Desktop avec l'intégration WSL activée pour la distribution (Settings → Resources → WSL integration).

## Construire un site

À la main comme en intégration continue, dans l'image `8.5-dev`, depuis la racine du dépôt du site (code dans `app/`) :

```bash
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/app:/app" -w /app ghcr.io/zelenyi/php:8.5-dev \
  sh -c 'composer install --no-dev --optimize-autoloader && composer check-platform-reqs'
```

Jamais `--ignore-platform-reqs` : `check-platform-reqs` vérifie que l'image de production a tout ce que demande le `composer.lock`.

## Construction et publication

[`build.yml`](.github/workflows/build.yml) : construction de `prod` sans cache, puis de `dev` sur ses couches, contrôles ([`check-image.sh`](tests/check-image.sh)), publication sur `main` seulement, avec le `GITHUB_TOKEN` du job. Une PR construit et contrôle sans publier.

En local, depuis la racine du dépôt :

```bash
docker build --pull --no-cache --target prod -t ghcr.io/zelenyi/php:8.5 php/8.5
docker build --target dev -t ghcr.io/zelenyi/php:8.5-dev php/8.5
sh tests/check-image.sh 8.5
```

APCu et Xdebug sont pris dans leur dernière version stable à chaque construction ; Composer suit sa version mineure (`composer:2.11`), mise à jour par Dependabot.

## Retour arrière

Une construction défectueuse se contourne site par site en épinglant le tag daté précédent dans le fichier Compose du site (`ghcr.io/zelenyi/php:8.5-AAAAMMJJ`), le temps de corriger ici ; puis retour à `8.5`. Tags disponibles : page du paquet, onglet « Versions ».

## Nouvelle version de PHP

Dependabot ignore l'image `php` : les correctifs (8.5.x) arrivent avec la construction hebdomadaire, et le passage à une nouvelle version se décide d'après la fin de support de celle en service. Dossier `php/8.6/` créé à côté (copie de `php/8.5/`), version ajoutée à la matrice de `build.yml`. Les sites passent ensuite un par un ; `php/8.5/` est retiré quand plus aucun ne s'en sert.

Le client MariaDB vient de Debian : changer de version de Debian dans une nouvelle image change aussi sa version, à garder alignée sur celle du serveur MariaDB.

## Workflow suspendu

GitHub suspend les workflows planifiés d'un dépôt public sans activité depuis 60 jours : l'image n'est alors plus reconstruite (signe : l'image tirée a plus de 8 jours). Réactivation :

```bash
gh workflow enable build.yml -R Zelenyi/images
gh workflow run build.yml -R Zelenyi/images
```
