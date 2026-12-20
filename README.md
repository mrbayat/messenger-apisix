# Messenger APISIX Gateway

Apache APISIX API Gateway برای messenger — شامل **APISIX**، **Dashboard**، **etcd** و سرویس **migrate** برای اعمال کانفیگ declarative.

این ریپو تنها منبع حقیقت (source of truth) کانفیگ gateway است: هر تغییری باید از طریق فایل‌های `apisix-config/` و سرویس `migrate` اعمال شود، نه مستقیم روی Admin API یا Dashboard.

## Stack

| Service   | Image                                      | Port(s)                          |
|-----------|--------------------------------------------|----------------------------------|
| APISIX    | `apache/apisix:3.19.0-debian`              | `9080`, `9443`, `9180`, `9099`, `9092` |
| Dashboard | `apache/apisix-dashboard:3.0.1-alpine`     | `9000` (اختیاری، `--profile dashboard`) |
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
│   ├── apisix/plugins/
│   │   ├── jwt-header-injector.lua
│   │   └── body-contact-extractor.lua
│   └── messenger/headers.lua              # helper مشترک پلاگین‌ها
├── scripts/
│   ├── migrate.sh
│   ├── apply-upstream.sh
│   ├── update_arvan_ips.py                # همگام‌سازی IPهای ArvanCloud
│   └── lib/apisix_config.py               # migrate / validate / prune
├── loadtest/                              # k6: http.js و ws.js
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

0. **validate** (آفلاین): JSON معتبر، ارجاع‌های `service_id` / `upstream_id`، وجود overlay محیط، routeهای تکراری. با اولین خطا هیچ‌چیز اعمال نمی‌شود.
1. اعمال `apisix-config/plugin-metadata/` (مثلاً collector مربوط به OpenTelemetry)
2. اعمال همه global ruleهای `apisix-config/global-rules/` (مثلاً OpenTelemetry)
3. اعمال همه upstreamهای `apisix-config/upstreams/` با overlay محیط
4. اعمال همه consumerهای `apisix-config/consumers/` (secret از `$ENV://VAR` در `.env`)
5. اعمال همه serviceهای `apisix-config/services/`
6. اعمال همه routeهای `apisix-config/routes/` (با توجه به فلگ‌های `flags/<APISIX_ENV>/`)
7. **prune**: منابعی که در APISIX هستند ولی دیگر در ریپو نیستند (`MIGRATE_PRUNE`):
   - `report` (پیش‌فرض): فقط با `ORPHAN …` لاگ می‌شوند
   - `delete`: حذف می‌شوند — بعد از یک بار بررسی خروجی `report` همین را در `.env` بگذارید
   - `off`: بررسی نمی‌شود

بدون prune، route‌ای که فایلش از git حذف شده برای همیشه در etcd زنده می‌ماند.

با فولدرهای خالی، migrate فقط bootstrap می‌کند و با پیام `No … found` موفق تمام می‌شود.

با هر `docker compose up -d` / ری‌استارت کانتینر `migrate` دوباره اجرا می‌شود.

```bash
# مشاهده لاگ migration
docker compose -f docker-compose.yml -f docker-compose-local.yml logs -f migrate

# اجرای دستی یک‌بار روی هاست
export APISIX_ADMIN_KEY=...
APISIX_ENV=local MIGRATE_ONCE=1 ./scripts/migrate.sh

# فقط اعتبارسنجی (مناسب CI؛ به APISIX نیاز ندارد)
APISIX_ENV=qa python3 scripts/lib/apisix_config.py validate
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

| Endpoint              | URL                         | Auth / دسترسی                              |
|-----------------------|-----------------------------|--------------------------------------------|
| Gateway (HTTP)        | http://\<host\>:9080         | عمومی                                      |
| Gateway (HTTPS)       | https://\<host\>:9443        | عمومی                                      |
| Admin API             | http://127.0.0.1:9180       | Header `X-API-KEY`؛ فقط loopback           |
| Control API           | http://127.0.0.1:9092       | فقط loopback                               |
| Prometheus metrics    | http://127.0.0.1:9099       | فقط loopback (یا `apisix:9099` روی `shared_network`) |
| Dashboard             | http://127.0.0.1:9000       | اختیاری؛ `--profile dashboard`             |

پورت‌های مدیریتی روی `APISIX_MGMT_BIND` (پیش‌فرض `127.0.0.1`) publish می‌شوند. برای دسترسی از راه دور از SSH tunnel استفاده کنید:

```bash
ssh -L 9180:127.0.0.1:9180 <gateway-host>
```

```bash
curl -s http://localhost:9180/apisix/admin/routes -H "X-API-KEY: $APISIX_ADMIN_KEY"
```

Dashboard پیش‌فرض خاموش است چون مستقیم در etcd می‌نویسد و ریپو را دور می‌زند. فقط برای مشاهده:

```bash
docker compose -f docker-compose.yml -f docker-compose-local.yml --profile dashboard up -d dashboard
```

## احراز هویت و هدرهای هویتی

| Plugin | کار |
|--------|-----|
| `jwt-auth` | اعتبارسنجی امضا و انقضای توکن (`store_in_ctx: true`) |
| `consumer-restriction` | سرویس‌های private فقط `jwtAccessMobile` / `jwtAccessWeb`؛ routeهای QR فقط `jwtAnon` |
| `jwt-header-injector` (custom) | حذف هدرهای هویتی کلاینت، سپس تزریق claimهای توکنِ **تأییدشده** |
| `body-contact-extractor` (custom) | فیلد `contact` از JSON body → `X-OTP-Contact` و متغیر `$otp_contact_key` |

هدرهایی که upstream می‌تواند بدون قید به آن‌ها اعتماد کند (همیشه توسط gateway بازنویسی می‌شوند):

| Header | منبع |
|--------|------|
| `X-User-Id`, `X-Device-ID`, `X-Platform-Id`, `X-User-Role`, `X-User-Display-Name`, `X-Token-Expire-Time` | claimهای `userId`, `deviceId`, `platform`, `role`, `displayName`, `exp` |
| `X-Client-IP` | IP واقعی کلاینت (بعد از `ar-real-ip`) |

نکته‌ها:

- هر سرویس جدیدِ نیازمند احراز هویت باید هر سه پلاگین `jwt-auth` (با `store_in_ctx: true`)، `consumer-restriction` و `jwt-header-injector` را داشته باشد؛ بدون `store_in_ctx` هیچ هدری تزریق نمی‌شود.
- روی سرویس‌های `auth-public-*` پلاگین فقط هدرها را پاک می‌کند. استثنا: `X-Device-ID` و `X-Platform-Id` که آن‌جا ذاتاً ادعای خود کلاینت‌اند (`preserve_client_headers`).
- `app-version-admin-service` هنوز در gateway احراز هویت ندارد (خارج از محدودهٔ این تغییرات).

## Rate limit

| لایه | Policy | رفتار هنگام خطا | کاربرد |
|------|--------|------------------|--------|
| `limit-req` | `local` | — | هموارسازی burst روی همهٔ routeها |
| `limit-count` معمولی | `local` | — (وابستگی خارجی ندارد) | جلوگیری از سوءاستفادهٔ عمومی |
| `limit-count` حساس | `redis` | fail-closed | OTP، two-step، refresh، QR complete، تغییر ایمیل، check-user |
| `limit-conn` | `local` | — | اتصال هم‌زمان (OTP، آپلود، WebSocket) |

- شمارنده‌های `local` به‌ازای هر instance از gateway هستند؛ با N instance سقف مؤثر تا N برابر می‌شود. فقط routeهای حساس به Redis وابسته‌اند، پس کندی یا قطعی Redis بقیهٔ ترافیک را متوقف نمی‌کند.
- OTP بر اساس contact نرمال‌شده محدود می‌شود (send: ۵ در ۵ دقیقه، verify: ۱۰ در ۵ دقیقه) به‌علاوهٔ یک سقف شل‌تر per-IP (۳۰ و ۱۰۰ در ۵ دقیقه)، چون پشت CGNAT اپراتورها هزاران کاربر یک IP دارند.
- WebSocket: حداکثر ۱۵ سوکت هم‌زمان به‌ازای هر کاربر.
- `flags/<env>/<service-id>.json` با `rate_limit_enabled: false` پلاگین‌های limit را برای آن سرویس در آن محیط حذف می‌کند (route سوکت چون `service_id` ندارد همیشه محدود است).

## تنظیمات ظرفیت

| Variable | پیش‌فرض | توضیح |
|----------|---------|-------|
| `APISIX_WORKERS` | `auto` | تعداد worker؛ در کانتینر با CPU limit عدد صریح بدهید |
| `APISIX_NOFILE` | `1048576` | سقف file descriptor کانتینر و workerها |
| `OTEL_SAMPLING_RATIO` | `0.05` (local: `1`) | سهم درخواست‌های trace‌شده |
| `MIGRATE_PRUNE` | `report` | رفتار با منابع یتیم در etcd |

- هر WebSocket پروکسی‌شده ۲ اتصال مصرف می‌کند؛ ظرفیت هر worker حدود `worker_connections / 2` (فعلاً ~۶۵ هزار) است.
- از gateway به **یک** node از upstream حداکثر حدود ۶۴ هزار اتصال هم‌زمان ممکن است (محدودیت پورت مبدأ). برای سوکت بیشتر، `socket-gateway-service` را چند node کنید؛ upstream آن با `chash` روی `X-User-Id` تنظیم شده تا polling و upgrade هر کاربر به یک node برسد.
- همهٔ upstreamها health check فعال (TCP) و passive دارند؛ با بیش از یک node، node خراب خودکار کنار گذاشته و برگردانده می‌شود.
- فهرست IPهای ArvanCloud را دوره‌ای همگام کنید (مثلاً cron هفتگی با `--check`):

```bash
python3 scripts/update_arvan_ips.py --check   # exit 1 اگر قدیمی باشد
python3 scripts/update_arvan_ips.py           # بازنویسی config.yaml
docker compose exec apisix apisix reload
```

## تست بار

با [k6](https://k6.io) و فقط روی محیط غیر production (توکن با secret موبایل ساخته می‌شود):

```bash
export JWT_ACCESS_MOBILE_SECRET=...

# HTTP: نرخ هدف کل (req/s) روی USERS کاربر مصنوعی
k6 run -e BASE_URL=http://<gateway>:9080 -e RATE=2000 -e USERS=5000 -e DURATION=10m loadtest/http.js

# WebSocket: تعداد اتصال هم‌زمان
k6 run -e BASE_URL=ws://<gateway>:9080 -e CONNECTIONS=20000 -e RAMP=5m -e HOLD=10m loadtest/ws.js
```

`RATE / USERS` را زیر سقف per-user نگه دارید، وگرنه rate limiter را اندازه می‌گیرید نه gateway را. پاسخ‌های 429 جدا شمرده می‌شوند و خطا نیستند.

## Secrets از `.env`

| Variable | مصرف |
|----------|------|
| `APISIX_ADMIN_KEY` / `APISIX_VIEWER_KEY` | Admin API (اجباری، بدون پیش‌فرض) |
| `JWT_ACCESS_WEB_SECRET` / `JWT_ACCESS_MOBILE_SECRET` / `JWT_ANON_SECRET` | secretهای consumer JWT (اجباری، سه مقدار متفاوت) |
| `DASHBOARD_*` | لاگین Dashboard (فقط با profile) |
| `REDIS_HOST` / `REDIS_PASSWORD` | rate-limit routeهای حساس |

همه را با `openssl rand -hex 32` بسازید.

## قبل از production

موارد زیر به تصمیم زیرساختی نیاز دارند و در این ریپو پیاده نشده‌اند:

1. **overlay و flags محیط prod** (`overlays/prod/`, `flags/prod/`) با آدرس واقعی سرویس‌ها و حداقل دو node برای هر upstream.
2. **چند instance از APISIX** پشت load balancer؛ یک کانتینر تکی نقطهٔ خرابی واحد است و هر restart آن همهٔ WebSocketها را قطع می‌کند.
3. **etcd سه‌نودی** (یا حالت standalone بدون etcd) و فعال‌کردن auth روی etcd.
4. **Redis با HA** (Sentinel یا Cluster) برای شمارنده‌های حساس.
5. **TLS**: اگر ترافیک فقط از ArvanCloud می‌آید، origin را با فایروال به رنج‌های Arvan محدود کنید.
6. access logها در Elasticsearch دیگر هدرهای درخواست (از جمله `Authorization` و `Cookie`) را ندارند؛ ایندکس‌های قدیمی `messenger-apisix-access-*` که این هدرها را دارند پاک یا محدود شوند.
