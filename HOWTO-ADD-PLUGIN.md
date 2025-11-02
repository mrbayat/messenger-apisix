# راهنمای اضافه کردن پلاگین validate-otp-request به Route

این راهنما روش‌های مختلف اضافه کردن پلاگین `validate-otp-request` به یک route را شرح می‌دهد.

---

## 🎯 روش‌های مختلف

### 1️⃣ استفاده از Dashboard (روش بصری - توصیه شده)

#### مرحله 1: ورود به Dashboard
1. به آدرس `http://localhost:9003` بروید
2. با اطلاعات زیر وارد شوید:
   - **Username:** `admin`
   - **Password:** `admin@123456`

#### مرحله 2: ایجاد یا ویرایش Route
1. از منوی سمت چپ، روی **Routes** کلیک کنید
2. یکی از این کارها را انجام دهید:
   - برای route جدید: روی دکمه **Create** کلیک کنید
   - برای route موجود: روی دکمه **Edit** روبروی route کلیک کنید

#### مرحله 3: اضافه کردن پلاگین
1. در صفحه تنظیمات Route، بخش **Plugins** را پیدا کنید
2. **نکته مهم:** ممکن است پلاگین `validate-otp-request` را در لیست پلاگین‌ها نبینید
3. اگر پلاگین در لیست نبود، از روش‌های 2 یا 3 استفاده کنید

---

### 2️⃣ استفاده از Admin API (روش برنامه‌نویسی)

#### ایجاد Route جدید با پلاگین

```bash
curl -X PUT "http://localhost:9091/apisix/admin/routes/otp-route" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "otp-route",
    "desc": "Route for OTP sending with validation",
    "uri": "/api/auth/v1/otp/send",
    "methods": ["POST"],
    "plugins": {
      "validate-otp-request": {}
    },
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    }
  }'
```

#### مثال کامل با upstream واقعی

```bash
curl -X PUT "http://localhost:9091/apisix/admin/routes/otp-route" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "otp-route",
    "uri": "/api/auth/v1/otp/send",
    "methods": ["POST"],
    "plugins": {
      "validate-otp-request": {},
      "proxy-rewrite": {
        "regex_uri": ["^/api/auth/v1/(.*)", "/api/v1/$1"]
      },
      "cors": {
        "allow_origins": "*",
        "allow_methods": "POST, OPTIONS",
        "allow_headers": "Content-Type"
      }
    },
    "upstream": {
      "type": "roundrobin",
      "scheme": "http",
      "nodes": {
        "your-backend-service:8080": 1
      }
    }
  }'
```

#### اضافه کردن پلاگین به Route موجود

```bash
# 1. ابتدا route فعلی را بخوانید
curl -s "http://localhost:9091/apisix/admin/routes/YOUR_ROUTE_ID" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" > route_config.json

# 2. فایل را ویرایش کنید و پلاگین را اضافه کنید:
# "plugins": {
#   "validate-otp-request": {},
#   ... other plugins ...
# }

# 3. route را آپدیت کنید
curl -X PUT "http://localhost:9091/apisix/admin/routes/YOUR_ROUTE_ID" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -H 'Content-Type: application/json' \
  -d @route_config.json
```

---

### 3️⃣ استفاده از فایل JSON

می‌توانید تنظیمات route را در یک فایل JSON بنویسید و سپس آن را اعمال کنید:

#### فایل: `route-otp.json`
```json
{
  "name": "otp-route",
  "uri": "/api/auth/v1/otp/send",
  "methods": ["POST"],
  "plugins": {
    "validate-otp-request": {}
  },
  "upstream": {
    "type": "roundrobin",
    "nodes": {
      "httpbin.org:80": 1
    }
  }
}
```

#### اعمال فایل:
```bash
curl -X PUT "http://localhost:9091/apisix/admin/routes/otp-route" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -H 'Content-Type: application/json' \
  -d @route-otp.json
```

---

## 🧪 تست پلاگین

### تست 1: شماره تماس معتبر
```bash
curl -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "+989123456789"}' \
  -v
```

**نتیجه مورد انتظار:**
- اگر upstream پاسخ دهد: ✅ درخواست با موفقیت به backend ارسال می‌شود
- اگر upstream در دسترس نباشد: ❌ خطای 502 (Bad Gateway)

### تست 2: شماره تماس نامعتبر
```bash
curl -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "invalid"}' \
  -v
```

**نتیجه مورد انتظار:**
```json
{
  "error": "Invalid contact number"
}
```
- Status Code: `400 Bad Request`

### تست 3: درخواست بدون فیلد contact
```bash
curl -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"other_field": "value"}' \
  -v
```

**نتیجه مورد انتظار:** Status Code `400`

### تست 4: درخواست GET (نباید اعتبارسنجی شود)
```bash
curl -X GET "http://localhost:9080/api/auth/v1/otp/send?contact=+989123456789" \
  -v
```

**نتیجه مورد انتظار:** پلاگین اعتبارسنجی نمی‌کند (چون method GET است)

---

## 📝 مثال‌های پیشرفته

### ترکیب با Rate Limiting
```json
{
  "uri": "/api/auth/v1/otp/send",
  "methods": ["POST"],
  "plugins": {
    "validate-otp-request": {},
    "limit-req": {
      "rate": 5,
      "burst": 2,
      "key": "remote_addr",
      "rejected_code": 429
    }
  },
  "upstream": {
    "type": "roundrobin",
    "nodes": {
      "backend:8080": 1
    }
  }
}
```

### ترکیب با JWT Authentication
```json
{
  "uri": "/api/auth/v1/otp/send",
  "methods": ["POST"],
  "plugins": {
    "validate-otp-request": {},
    "jwt-auth": {}
  },
  "upstream": {
    "type": "roundrobin",
    "nodes": {
      "backend:8080": 1
    }
  }
}
```

### استفاده از Service Discovery
```json
{
  "uri": "/api/auth/v1/otp/send",
  "methods": ["POST"],
  "plugins": {
    "validate-otp-request": {}
  },
  "service_id": "otp-service"
}
```

---

## 🔍 بررسی وضعیت

### لیست تمام Routes
```bash
curl -s "http://localhost:9091/apisix/admin/routes" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" | \
  python3 -m json.tool
```

### مشاهده Route خاص
```bash
curl -s "http://localhost:9091/apisix/admin/routes/otp-route" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" | \
  python3 -m json.tool
```

### تست بارگذاری پلاگین
```bash
curl -s "http://localhost:9091/apisix/admin/plugins/list" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" | \
  python3 -m json.tool | grep validate-otp-request
```

---

## ⚠️ نکات مهم

1. **Method:** پلاگین فقط در درخواست‌های **POST** کار می‌کند
2. **Path:** پلاگین فقط برای path دقیق `/api/auth/v1/otp/send` کار می‌کند
3. **Body:** درخواست باید JSON باشد و شامل فیلد `contact` باشد
4. **Validation:** شماره تماس باید:
   - بین 9 تا 15 کاراکتر باشد
   - فقط شامل اعداد باشد
   - می‌تواند با `+` شروع شود
5. **Dashboard:** اگر پلاگین در Dashboard نمایش داده نمی‌شود، از Admin API استفاده کنید

---

## 🚀 راه‌اندازی سریع

برای راه‌اندازی و تست سریع، از اسکریپت استفاده کنید:

```bash
chmod +x scripts/test-otp-plugin.sh
./scripts/test-otp-plugin.sh
```

یا به صورت دستی:

```bash
# 1. ایجاد route
curl -X PUT "http://localhost:9091/apisix/admin/routes/otp-test" \
  -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1" \
  -H 'Content-Type: application/json' \
  -d '{
    "uri": "/api/auth/v1/otp/send",
    "methods": ["POST"],
    "plugins": {"validate-otp-request": {}},
    "upstream": {
      "type": "roundrobin",
      "nodes": {"httpbin.org:80": 1}
    }
  }'

# 2. تست
curl -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "+989123456789"}' -v
```

---

## 📚 منابع بیشتر

- Admin API Docs: `http://localhost:9091/apisix/admin`
- Dashboard: `http://localhost:9003`
- پلاگین: `plugins/validate-otp-request.lua`

