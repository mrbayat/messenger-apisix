# Messenger APISIX Gateway

Apache APISIX API Gateway برای messenger — شامل **APISIX**، **Dashboard**، **etcd** و سرویس **migrate** برای اعمال کانفیگ declarative.

ساختار این ریپو از الگوی `apisix-gateway-service` گرفته شده است. تعریف‌های business (route / service / upstream) فعلاً خالی‌اند و به‌تدریج اضافه می‌شوند.

## Stack

| Service   | Image                                      | Port(s)                          |
|-----------|--------------------------------------------|----------------------------------|
| APISIX    | `apache/apisix:3.19.0-debian`              | `9080`, `9443`, `9180`, `9099`, `9092` |
| Dashboard | `apache/apisix-dashboard:3.0.1-alpine`     | `9000`                                 |
| etcd      | `bitnamilegacy/etcd:3.5.21`                | internal only                          |
| migrate   | `python:3.12-alpine`                       | —                                      |

## ساختار پروژه

```text
.
├── docker-compose.yml
├── docker-compose-local.yml
├── docker-compose-develop.yml
├── docker-compose-qa.yml
├── .env.example
├── apisix-config/                         # business config
│   ├── upstreams/
│   ├── consumers/
│   ├── services/
│   ├── routes/
│   ├── global-rules/                      # e.g. OpenTelemetry on all traffic
│   ├── plugin-metadata/                   # e.g. opentelemetry collector config
│   ├── flags/
│   │   ├── local/                         # per-service flags for local
│   │   ├── develop/
│   │   └── qa/
│   └── overlays/
│       ├── local/upstreams/
│       ├── develop/upstreams/
│       └── qa/upstreams/
├── conf/
│   ├── apisix/config.yaml
│   └── dashboard/conf.yaml.template
├── plugins/                               # custom Lua (extra_lua_path)
│   └── apisix/plugins/
│       ├── jwt-header-injector.lua
│       └── body-contact-extractor.lua
├── scripts/
│   ├── migrate.sh
│   ├── apply-upstream.sh
│   └── lib/apisix_config.py
└── README.md
```

## پیش‌نیاز

شبکه Docker مشترک باید از قبل وجود داشته باشد:

```bash
docker network create shared_network
```

## راه‌اندازی

```bash
cp .env.example .env

# local
docker compose -f docker-compose.yml -f docker-compose-local.yml up -d

# develop
docker compose -f docker-compose.yml -f docker-compose-develop.yml up -d

# qa
docker compose -f docker-compose.yml -f docker-compose-qa.yml up -d
```

### Migration خودکار

سرویس `migrate` بعد از healthy شدن APISIX اجرا می‌شود:

1. اعمال `apisix-config/plugin-metadata/` (مثلاً collector مربوط به OpenTelemetry)
2. اعمال همه global ruleهای `apisix-config/global-rules/` (مثلاً OpenTelemetry)
3. اعمال همه upstreamهای `apisix-config/upstreams/` با overlay محیط
4. اعمال همه consumerهای `apisix-config/consumers/` (secret از `$ENV://VAR` در `.env`)
5. اعمال همه serviceهای `apisix-config/services/`
6. اعمال همه routeهای `apisix-config/routes/` (با توجه به فلگ‌های `flags/<APISIX_ENV>/`)

با فولدرهای خالی، migrate فقط bootstrap می‌کند و با پیام `No … found` موفق تمام می‌شود.

با هر `docker compose up -d` / ری‌استارت کانتینر `migrate` دوباره اجرا می‌شود.

```bash
# مشاهده لاگ migration
docker compose -f docker-compose.yml -f docker-compose-local.yml logs -f migrate

# اجرای دستی یک‌بار روی هاست
export APISIX_ADMIN_KEY=...
APISIX_ENV=local MIGRATE_ONCE=1 ./scripts/migrate.sh
```

### افزودن business config (به‌تدریج)

| مسیر | محتوا |
|------|--------|
| `apisix-config/upstreams/*.json` | تعریف مشترک upstream **بدون** `nodes` |
| `apisix-config/overlays/<env>/upstreams/*.nodes.json` | فقط `nodes` برای همان محیط |
| `apisix-config/consumers/*.json` | consumerهای JWT (`secret` از `$ENV://…`) |
| `apisix-config/services/*.json` | service + `upstream_id` + پلاگین‌های مشترک (`cors` روی `auth-public-*`, `api-breaker` روی auth/group/signal/file-manager) |
| `apisix-config/routes/**/*.json` | routeها |
| `apisix-config/plugin-metadata/<plugin>.json` | metadata پلاگین‌ها (برای OTel الزامی است) |
| `apisix-config/global-rules/*.json` | قانون سراسری (`request-id`, `opentelemetry`, `prometheus`, `elasticsearch-logger`, …) |
| `apisix-config/flags/<env>/<service-id>.json` | مثلاً `{ "rate_limit_enabled": true }` — جدا برای `local` / `develop` / `qa` |

Access logها با `elasticsearch-logger` به ایندکس روزانهٔ `messenger-apisix-access-*` می‌روند (`ELASTICSEARCH_URL`). در Kibana یک data view روی همین الگو بسازید و با `service.name: messenger-apisix-gateway` فیلتر کنید. این جدا از data streamهای OTel (`logs-generic.otel-*`) است.

بعد از اضافه کردن فایل‌ها، `migrate` را ری‌استارت کن:

```bash
docker compose -f docker-compose.yml -f docker-compose-local.yml restart migrate
```

### Upstream بر اساس محیط

```bash
export APISIX_ADMIN_KEY=...

APISIX_ENV=local   ./scripts/apply-upstream.sh <upstream-id>
APISIX_ENV=develop ./scripts/apply-upstream.sh <upstream-id>
APISIX_ENV=qa      ./scripts/apply-upstream.sh <upstream-id>
```

## دسترسی‌ها

| Endpoint              | URL                         | Auth                                      |
|-----------------------|-----------------------------|-------------------------------------------|
| Gateway (HTTP)        | http://localhost:9080       | —                                         |
| Gateway (HTTPS)       | https://localhost:9443      | —                                         |
| Admin API             | http://localhost:9180       | Header `X-API-KEY`                        |
| Dashboard             | http://localhost:9000       | از `.env`                                 |
| Control API           | http://localhost:9092       | —                                         |
| Prometheus metrics    | http://localhost:9099       | —                                         |

### نمونه Admin API

```bash
curl -s http://localhost:9180/apisix/admin/routes \
  -H "X-API-KEY: $APISIX_ADMIN_KEY"
```

## پلاگین‌های سفارشی Messenger

| Plugin | کار |
|--------|-----|
| `jwt-header-injector` | IP واقعی → `X-Client-IP`؛ claimهای JWT → `X-User-*` |
| `body-contact-extractor` | فیلد `contact` از JSON body → `X-OTP-Contact` |

## Secrets از `.env`

| Variable | مصرف |
|----------|------|
| `APISIX_ADMIN_KEY` / `APISIX_VIEWER_KEY` | Admin API |
| `JWT_ACCESS_WEB_SECRET` / `JWT_ACCESS_MOBILE_SECRET` / `JWT_ANON_SECRET` | secretهای consumer JWT |
| `DASHBOARD_*` | لاگین Dashboard |
| `REDIS_HOST` / `REDIS_PASSWORD` | rate-limit plugins |

## امنیت (قبل از production)

1. کلیدها و رمزهای `.env` را عوض کنید.
2. `allow_admin` را به IPهای داخلی محدود کنید.
3. پورت‌های Admin / Control / Metrics را فقط روی شبکه خصوصی expose کنید.
