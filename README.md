<p align="center">
  <img src="assets/logo.svg" alt="WDT" width="360">
</p>

# WSL Developer Tools

Local development services for Windows 11, such as MariaDB, Redis, phpMyAdmin, etc., running in Docker inside WSL. It is a lightweight alternative to all-in-one bundles like WAMP/XAMPP/OSPanel - just describe the services you need in one config file and run one command.

![WDT dashboard](assets/dashboard.png)

## Contents

- [Features](#features)
- [Installation](#installation)
- [How to use](#how-to-use)
- [Config](#config)
  - [Add a module](#add-a-module)
  - [Run a module twice](#run-a-module-twice)
  - [Serve a folder](#serve-a-folder)
  - [Module keys](#module-keys)
- [Commands](#commands)
- [Good to know](#good-to-know)
- [Extras](#extras)
  - [Your app in a container](#your-app-in-a-container)
  - [Containers that call Windows](#containers-that-call-windows)
  - [Local domains and HTTPS](#local-domains-and-https)
  - [Back up a database](#back-up-a-database)
  - [Run a tool on demand](#run-a-tool-on-demand)
- [Project layout](#project-layout)
- [License](#license)

## Features
- **A module is a few lines.** Each module is one container, described in `config.json` by an image, ports, environment variables and a data folder. MariaDB, Redis, phpMyAdmin and RedisInsight come as working examples - just copy one to add PostgreSQL or any other image from [Docker Hub](https://hub.docker.com/search).
- **Configured, not hacked.** Images, ports and passwords are values in `config.json`. To change something, edit a value and run `wdt apply`.
- **Lives with WSL.** Services start when WSL starts (a terminal, any `wdt` command, or any `wsl.exe` command that runs something in it) and keep running until `wsl --shutdown`. To have them ready as soon as you sign in to Windows, run `wdt autostart on`.
- **Local only.** Ports listen on `127.0.0.1`, so they are reachable from Windows but not from the network. Data lives in Docker volumes inside WSL and survives restarts.
- **Dashboard.** A terminal-style page at <http://127.0.0.1:7000> shows every module with its live state, address, variables and ready-to-paste connection settings. Passwords and other secrets stay masked until you press `s`, and the copy buttons copy the real values.

## Installation

Requirements: Windows 11 with an up-to-date [WSL](https://learn.microsoft.com/windows/wsl/install) (2.5.7 or newer: `wsl --update`), Ubuntu (`wsl --install -d Ubuntu-24.04`; Debian works too) and [Git](https://git-scm.com/install/windows) (`winget install --id Git.Git -e --source winget`, then open a new terminal). WDT uses your [default WSL distro](https://learn.microsoft.com/windows/wsl/basic-commands#set-default-linux-distribution): if `wsl -l -v` doesn't mark Ubuntu with `*`, run `wsl --set-default Ubuntu-24.04`. If you have Docker Desktop, turn off its WSL integration for this distro (Settings → Resources → WSL integration): WDT needs Docker Engine inside WSL.

```powershell
# Clone the repository
git clone https://github.com/zakandaiev/wsl-dev-tools.git

# Go to the folder
cd wsl-dev-tools

# Install (PowerShell runs scripts from the current folder only with .\)
.\wdt install
```

`install` turns on systemd in WSL, installs [Docker Engine](https://docs.docker.com/engine/install/ubuntu/) from Docker's apt repository and jq, adds you to the `docker` group, links `wdt` into `/usr/local/bin`, creates `config.json` and adds this folder to your Windows Path, so in any new terminal `wdt` works from any folder. It asks for your WSL password for the steps that need `sudo`. If `install` asks for it, run `wsl --shutdown` once to apply the changes, and run `.\wdt install` again when it says so. If the distro already has Docker Engine, `install` keeps it: WDT needs Engine 25 and Compose 2.24 or newer.

To update WDT, pull the new version in this folder and create the containers again; the data stays. `git pull` leaves `config.json` and your files in `modules/` as they are, and new examples appear in `config.example.json`:

```powershell
git pull
wdt down
wdt apply
```

## How to use

```powershell
# Open the config (the first time, it is copied from config.example.json)
wdt config

# Apply settings (create, update or remove containers to match the config)
wdt apply

# Start all enabled modules
wdt start

# Stop all modules (data stays, they start again with WSL or wdt start)
wdt stop

# Open the dashboard in your browser
wdt open
```

## Config

`config.json` is the only file you edit. `wdt config` creates it from `config.example.json`, which has these modules as working examples by default:

| Module | Image | What it is | Address |
| --- | --- | --- | --- |
| `mariadb` | [`mariadb:12`](https://hub.docker.com/_/mariadb) | SQL database server | `127.0.0.1:3306` |
| `phpmyadmin` | [`phpmyadmin:5`](https://hub.docker.com/_/phpmyadmin) | Web UI for MariaDB | <http://127.0.0.1:8080> |
| `redis` | [`redis:8-alpine`](https://hub.docker.com/_/redis) | In-memory key-value store | `127.0.0.1:6379` |
| `redisinsight` | [`redis/redisinsight:latest`](https://hub.docker.com/r/redis/redisinsight) | Web UI for Redis | <http://127.0.0.1:5540> |

If you don't need some of these modules, disable them (`"enabled": false`) or remove them from the config.

Log in to MariaDB with `root`/`root` and to Redis with `admin`/`admin`. In app configs, use `127.0.0.1` rather than `localhost`, because ports are forwarded over IPv4 only.

The dashboard is built in, so it has only a port and an on/off switch: `"dashboard": { "enabled": true, "port": 7000 }`. It is an nginx container (`dashboard/compose.yaml`) that serves the page `dashboard/index.html` and `config.json` straight from this folder. Nothing is copied into WSL: it sees Windows drives as `/mnt/<drive>/...`, Docker mounts the folder into the container, and the page always shows the config as it is on disk.

### Add a module

Say you need PostgreSQL. Add a block like the MariaDB one, with the image, the ports, the variables and the data folder that [the image's page on Docker Hub](https://hub.docker.com/_/postgres) lists (MariaDB's `healthcheck` and `snippets` fit only MariaDB):

```json
"postgres": {
  "image": "postgres:18",
  "ports": [
    "5432:5432"
  ],
  "env": {
    "POSTGRES_USER": "admin",
    "POSTGRES_PASSWORD": "admin"
  },
  "data": "/var/lib/postgresql"
}
```

Run `wdt apply`, and PostgreSQL is at `127.0.0.1:5432`, with its data in the `wdt_postgres_data` volume. A web UI for it is one more module:

```json
"pgadmin": {
  "image": "dpage/pgadmin4:9",
  "ports": [
    "5050:80"
  ],
  "env": {
    "PGADMIN_DEFAULT_EMAIL": "admin@example.com",
    "PGADMIN_DEFAULT_PASSWORD": "admin"
  },
  "data": "/var/lib/pgadmin",
  "needs": [
    "postgres"
  ]
}
```

[pgAdmin](https://www.pgadmin.org/docs/pgadmin4/latest/container_deployment.html) wants an email with a real-looking domain, so `.local` or `.test` won't do. Modules reach each other by name, so in pgAdmin you add a server with the host `postgres` and the user `admin`.

### Run a module twice

A module can run more than once, each copy under its own name. Say two projects use one Redis: their keys can clash, and clearing the cache of one clears the other's too. To give one of them a Redis of its own, copy the whole `redis` block under a new name, e.g. `redis-blog`, and change its port on Windows: `"ports": ["6380:6379"]`. Run `wdt apply` and point that project at `127.0.0.1:6380`; other modules reach the copy at `redis-blog:6379`.

The copy has its own container, `wdt-redis-blog`, and its own data, in the `wdt_redis-blog_data` volume. Its snippets need no edits: templates like `{port}` and `{name}` point to the module they are in, so the dashboard shows the new port.

RedisInsight takes more connections from the same variables with a number at the end: add these to its `env`, and `redis-blog` to its `needs`:

```json
"env": {
  "RI_REDIS_HOST1": "redis-blog",
  "RI_REDIS_USERNAME1": "{redis-blog.env.REDIS_USER}",
  "RI_REDIS_PASSWORD1": "{redis-blog.env.REDIS_PASSWORD}"
}
```

### Serve a folder

`files` mounts folders too, so a static file server is [nginx](https://hub.docker.com/_/nginx) plus one line:

```json
"images": {
  "image": "nginx:stable-alpine",
  "ports": [
    "7001:80"
  ],
  "files": {
    "D:/Pictures": "/usr/share/nginx/html"
  }
}
```

Files open by their address, e.g. <http://127.0.0.1:7001/cat.jpg>, and new ones show up at once. nginx doesn't list folders by default, so `/` answers 403: the dashboard's open button shows that error, and a `healthcheck` has to ask for a real file. For a listing, mount your own nginx config with [`autoindex on;`](https://nginx.org/en/docs/http/ngx_http_autoindex_module.html) from `modules/images/`.

### Module keys

A module's key in `config.json` is its name: lowercase letters, digits and `-`; `dashboard` is taken by the built-in one. Its container is `wdt-<name>`, and other modules reach it at the host name `<name>`.

Most modules need only these:

| Key | What it does |
| --- | --- |
| `image` | Docker image with a tag, e.g. `postgres:18`. Pin the tag that runs in production. Required. |
| `enabled` | `false` turns the module off: `apply` removes its container and keeps its data. Default: `true`. |
| `ports` | `"<port on Windows>:<port in the container>"`, with `/udp` at the end for UDP, always on `127.0.0.1`. The first one is the module's main port. |
| `env` | Environment variables of the container, as listed on the image's Docker Hub page. |
| `data` | Path in the container to keep in the `wdt_<name>_data` volume: the folder where the image keeps its data, as its Docker Hub page lists it. Data in any other folder that the image declares a volume for is lost with the container. |
| `needs` | Modules that start first. On the dashboard, each module lists the modules that use it. |

Extras, for when a module needs more:

| Key | What it does |
| --- | --- |
| `command` | Replaces the image's command, e.g. to pass server flags. A string is split into arguments at spaces, and quotes keep an argument with spaces together; there is no shell. A list gives the arguments as they are. |
| `files` | Read-only mounts: a file or folder → a path in the container, like `-v <source>:<path>` in Docker Hub examples. The source is a path in the repo (e.g. init scripts from `modules/<name>/`), on Windows (`D:/Pictures`) or in WSL, and it must exist. |
| `healthcheck` | Shell command that exits with 0 while the service works. `wdt status` and the dashboard show the result. |
| `snippets` | Ready-to-paste connection settings for the dashboard. |
| `compose` | Any other [Docker Compose service fields](https://docs.docker.com/reference/compose-file/services/), merged over the ones WDT makes: objects merge key by key, and `volumes`, `ports`, `environment` and `labels` add to WDT's. |

Files that a module needs, such as a `Dockerfile`, a config or init scripts, go in `modules/<name>/`. Git ignores everything in `modules/`, so `git pull` leaves your files as they are.

Any value can take another value with a template, so each password is written once: `{env.MARIADB_ROOT_PASSWORD}` from the same module, `{mariadb.env.MARIADB_ROOT_PASSWORD}` from another one, `{host}` and `{port}` (`127.0.0.1` and the main port on Windows, for snippets), `{mariadb.port}`, or `{name}` (the module's name). The filters `|url`, `|env` and `|php` escape a value for a URL, a `.env` file or a single-quoted PHP string. `${NAME}` isn't a template: it is left for the shell of a `healthcheck`. To keep text like `{1..10}` from being read as a template, write `\\{` in JSON; other braces need no escape. Only `ports` take no templates. `config.schema.json` gives editors like [VS Code](https://code.visualstudio.com/docs/languages/json#_json-schemas-and-settings) autocomplete and hints for all keys.

Most database images read their users and passwords only on the first start, with an empty volume. To change them later, change them in the database itself, or delete its data with `wdt purge <module>` and run `wdt apply`.

The examples show the extras: Redis turns its passwordless `default` user off with `command`, and both MariaDB and Redis have a `healthcheck` and `snippets`.

## Commands

Run commands as `wdt <command>` from PowerShell, cmd, Git Bash or a WSL terminal:

| Command | What it does |
| --- | --- |
| `install` | Sets up WSL, Docker and the `wdt` command; safe to run again |
| `config` | Opens `config.json` in your default JSON editor, copying it from `config.example.json` first |
| `apply` | Brings containers in line with `config.json` (creates, updates, removes) |
| `start` | Starts all enabled modules |
| `stop` | Stops all modules until `wdt start` or the next WSL start; data stays |
| `status` | Shows modules, ports and health |
| `logs <module>` | Follows a module's log |
| `open` | Opens the dashboard in your browser |
| `update` | Pulls newer images for your tags, then applies |
| `down` | Stops and removes all containers until the next `apply`; data stays |
| `purge <module>` | Deletes a module's data (asks first) |
| `autostart on\|off` | Turns on or off starting WSL, and with it the services, when you sign in to Windows |
| `compose ...` | Runs raw `docker compose` on this project, e.g. `wdt compose exec redis redis-cli --user admin --askpass` |
| `help` | Lists the commands; `wdt` without a command does the same |

If you turn a module off (or delete it) and run `apply`, its container is removed but its data is kept. For anything the config doesn't cover, like [a tool that runs on demand](#run-a-tool-on-demand), use `compose.override.yaml`: it is plain Docker Compose and is [merged last](https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/), and the dashboard shows its services too.

Under the hood, `apply` turns `config.json` into `.wdt/compose.json` and runs Docker Compose on it together with `dashboard/compose.yaml` and `compose.override.yaml`; `wdt compose config` shows the merged result.

The default credentials are meant for local development only. The dashboard shows them to anyone who can open it, that is, anyone on this computer. It reads container states through the Docker socket, and its nginx lets through only one read-only call of the Docker API. Keep this folder where only you can write, e.g. in your user profile: WDT and the dashboard run what is in it, and on a second drive new folders are writable by every account on the PC.

## Good to know

- When a module doesn't work, `wdt status` shows its state with a hint, and `wdt logs <module>` shows what the service itself says.
- `install` sets `instanceIdleTimeout=-1` in [`%UserProfile%\.wslconfig`](https://learn.microsoft.com/windows/wsl/wsl-config#wslconfig) (the "Keep WSL running" switch of WSL Settings). Without it, WSL stops 15 s after you close the last terminal, and the services with it. With it, every distro you start keeps running until `wsl --shutdown`, or until you sign out of Windows.
- `apply` refuses a port that is already taken and names the owner, e.g. an apt-installed `redis-server` in WSL or a Windows program. A Windows program on a port would quietly get the connections that are meant for WSL.
- `needs` sets the order for `apply`, `start` and `stop`. When WSL starts, Docker starts all containers at once.
- In WSL's default [NAT networking](https://learn.microsoft.com/windows/wsl/networking#default-networking-mode-nat), only TCP ports reach Windows: a `/udp` port works between containers and inside WSL.
- PowerShell mangles arguments with `&`, `|` or quotes on their way to `wdt`. Put `--%` after `wdt` to pass the rest of the line as it is: `wdt --% compose exec mariadb sh -c "ls /var/lib/mysql | head"`. In cmd, put such arguments in quotes, and in a batch file write `call wdt ...`, or the batch file ends there. cmd's warning that UNC paths are not supported, when you run `wdt` in a `\\wsl.localhost` folder, does no harm.
- Run `wdt autostart off` before you remove or rename the distro. Otherwise Windows shows an error at every sign-in, until you remove the task with `schtasks /Delete /TN wsl-dev-tools /F`.
- To remove WDT, run `wdt autostart off` and `wdt down` before you delete this folder: the containers have `restart: always`, so otherwise they come back with WSL and keep their ports. `wdt purge <module>` deletes a module's data. Then run `sudo rm /usr/local/bin/wdt` in WSL, take the folder that `install` added out of your user Path (this one, or `%LOCALAPPDATA%\wsl-dev-tools` for a repo inside WSL, which you can then delete), and remove `instanceIdleTimeout=-1` from `%UserProfile%\.wslconfig` if WSL doesn't need to keep running. Docker Engine and the images stay in WSL.

## Extras

Each of these is off until you use it.

### Your app in a container

To run the site itself next to its services, e.g. [PHP with Apache](https://hub.docker.com/_/php), give it a module whose image is built from a [`Dockerfile`](https://docs.docker.com/reference/dockerfile/) in `modules/<name>/` (`a2enmod rewrite` is for frameworks' pretty URLs):

```dockerfile
FROM php:8.5-apache
RUN docker-php-ext-install pdo_mysql && a2enmod rewrite
```

```json
"site": {
  "image": "wdt-site:local",
  "ports": [
    "8000:80"
  ],
  "env": {
    "DB_HOST": "mariadb",
    "DB_USERNAME": "root",
    "DB_PASSWORD": "{mariadb.env.MARIADB_ROOT_PASSWORD}"
  },
  "files": {
    "D:/Projects/site": "/var/www/html:rw"
  },
  "needs": [
    "mariadb"
  ],
  "compose": {
    "build": "modules/site"
  }
}
```

- `build` in `compose` builds the image from that folder, and `image` names the result. `apply` builds it only when no image of that name exists yet, so give it a name of your own, like `wdt-site:local`: with a taken name, such as the base image's, the module would run that image instead. After you change the `Dockerfile`, `wdt update` builds it again, on the newest base image.
- A `files` target that ends with `:rw` is mounted read-write, for apps that write their cache, logs or uploads. Read-only stays the default.
- Only the `Dockerfile` is built into the image; the code is mounted, so edits on Windows show up in the container at once, with no rebuild. PHP's OPcache may keep the old code for up to 2 s.
- The site reaches MariaDB by its module name and its port in the container: `new PDO('mysql:host=' . getenv('DB_HOST') . ';port=3306', getenv('DB_USERNAME'), getenv('DB_PASSWORD'))`.

A project on a Windows drive is slow for big frameworks: every file access crosses from WSL to Windows. Keep such a project inside WSL, e.g. `/home/<you>/site` (in Explorer: `\\wsl.localhost\Ubuntu-24.04\home\<you>\site`), and mount it with `"/home/<you>/site": "/var/www/html:rw"`. Apache can't write to your files there, so run the container as you with `"user": "1000:1000"` in `compose`, next to `build` (`id -u` and `id -g` in WSL give your numbers). File watchers in a container, like Vite or nodemon, don't notice changes made on a Windows drive, so turn on polling for a project there: [`server.watch.usePolling`](https://vite.dev/config/server-options#server-watch) in Vite, or `"CHOKIDAR_USEPOLLING": "true"` in `env`.

### Containers that call Windows

Some tools in a container connect to a program on Windows, e.g. [Xdebug](https://xdebug.org/docs/step_debug) in a PHP container to your IDE. The template `{windows}` is the address at which containers reach Windows, and WDT finds it again on every run:

```dockerfile
FROM php:8.5-apache
RUN docker-php-ext-install pdo_mysql && a2enmod rewrite && pecl install xdebug && docker-php-ext-enable xdebug
```

```json
"env": {
  "XDEBUG_MODE": "debug",
  "XDEBUG_CONFIG": "client_host={windows}"
}
```

Start a debug session the usual way, with a browser extension or the `XDEBUG_SESSION` cookie; an `idekey` in `XDEBUG_CONFIG` would start one on every request. In the IDE, let the debugger accept external connections on port 9003. Windows Firewall blocks connections from WSL, so allow that port once, in PowerShell as administrator:

```powershell
New-NetFirewallRule -DisplayName 'WSL: Xdebug' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 9003 -RemoteAddress (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss').NatNetwork
```

If you once answered "Cancel" to the IDE's own firewall prompt, Windows keeps a block rule for it, which wins over this one: find it in "Windows Defender Firewall with Advanced Security" under the inbound rules and delete it.

In WSL's default NAT networking, `{windows}` is the address of Windows in WSL's own network, which stays the same from one start to the next. If WSL ever says that it made a new NAT network, e.g. because a VPN took its addresses, run `wdt apply` and point the rule at the new network, as administrator: `Set-NetFirewallRule -DisplayName 'WSL: Xdebug' -RemoteAddress (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss').NatNetwork`. With [`networkingMode=mirrored`](https://learn.microsoft.com/windows/wsl/networking#mirrored-mode-networking) in `.wslconfig`, `{windows}` is the address of Windows in your local network: containers reach it only with `hostAddressLoopback=true` under `[experimental]` in `.wslconfig`, and when you move to another network, run `wdt apply`.

### Local domains and HTTPS

A proxy module gives your apps names like `site.localhost`. Browsers resolve every `*.localhost` to this computer by themselves, so the `hosts` file stays as it is. Put a [`Caddyfile`](https://caddyserver.com/docs/caddyfile) in `modules/caddy/`:

```caddyfile
{
	skip_install_trust
}

site.localhost {
	reverse_proxy site:80
}
```

```json
"caddy": {
  "image": "caddy:2-alpine",
  "ports": [
    "80:80",
    "443:443"
  ],
  "command": "caddy run --config /etc/caddy/Caddyfile --adapter caddyfile --watch",
  "data": "/data",
  "files": {
    "modules/caddy": "/etc/caddy"
  }
}
```

[Caddy](https://hub.docker.com/_/caddy) serves <https://site.localhost> with a certificate from [its own local authority](https://caddyserver.com/docs/automatic-https#local-https), redirects plain HTTP to it, and reloads by itself when you save the `Caddyfile`. For plain HTTP only, write the site as `http://site.localhost`. To make browsers trust the authority, add its root certificate to your Windows user once, in PowerShell from this folder, after the first visit to the site:

```powershell
.\wdt compose cp caddy:/data/caddy/pki/authorities/local/root.crt .wdt/caddy-root.crt
certutil -user -addstore Root .wdt\caddy-root.crt
```

Then restart the browser. Whoever has the authority's key can make certificates that your browsers trust for any site, so keep it local. After `wdt purge caddy`, Caddy makes a new authority: remove the old one with `certutil -user -delstore Root "Caddy Local Authority - 2026 ECC Root"` (with its year) and add the new one.

### Back up a database

A module's data lives in its Docker volume, which `wdt purge` deletes for good. To save all MariaDB databases into `.wdt\backup.sql` in this folder, and to load them back, in PowerShell:

```powershell
# Back up
wdt --% compose exec mariadb sh -c "mariadb-dump -uroot -p$MARIADB_ROOT_PASSWORD --all-databases --single-transaction > /tmp/backup.sql"
wdt compose cp mariadb:/tmp/backup.sql .wdt/backup.sql

# Restore
wdt compose cp .wdt/backup.sql mariadb:/tmp/backup.sql
wdt --% compose exec mariadb sh -c "mariadb -uroot -p$MARIADB_ROOT_PASSWORD < /tmp/backup.sql"
```

The password comes from the container's environment, so the commands work with any password. The dump goes through a file in the container: PowerShell has no `<`, and its `>` may change the encoding. Git ignores `.wdt/`, so a backup never ends up in a commit. Other databases work the same way, e.g. `pg_dumpall` and `psql` for PostgreSQL.

### Run a tool on demand

Modules run as long as WSL does. A tool that you call now and then, like [Composer](https://hub.docker.com/_/composer) for a PHP project, goes in `compose.override.yaml` in this folder instead:

```yaml
services:
  composer:
    image: composer:2
    profiles:
      - tools
    user: "1000:1000"
    volumes:
      - /mnt/d/Projects/site:/app
```

```powershell
wdt compose run --rm composer install
```

`profiles` keeps the service out of `apply` and `start`, and `--rm` removes its container when the command ends. Unlike `config.json`, this file takes WSL paths: `D:\Projects\site` is `/mnt/d/Projects/site`. `user` runs Composer as you, so that in a project inside WSL its files are yours, not root's. The image has only a few PHP extensions: if the project needs another one, Composer stops and names the flag that skips the check, e.g. `--ignore-platform-req=ext-gd`.

## Project layout

```text
wsl-dev-tools/
├── .wdt/                  # generated Compose file, backups (ignored by git)
├── assets/                # logo and screenshot of this README
├── core/                  # code of wdt, one file per area, and its jq programs
├── dashboard/             # dashboard page, favicon, nginx config, Compose file
├── modules/               # files your modules need (ignored by git)
├── compose.override.yaml  # your Compose additions (ignored by git)
├── config.example.json    # example config that wdt config copies
├── config.json            # your settings (ignored by git)
├── config.schema.json     # schema for autocomplete in editors
├── wdt                    # the command: runs in WSL, Git Bash hands it over
└── wdt.cmd                # runs wdt from PowerShell and cmd
```

## License

[MIT](LICENSE)
