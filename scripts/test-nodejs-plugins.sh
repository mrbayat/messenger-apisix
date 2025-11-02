#!/bin/bash

set -e

echo "=================================="
echo "  Testing Node.js Plugins"
echo "=================================="

ADMIN_API="http://localhost:9091/apisix/admin"
API_KEY="edd1c9f034335f136f87ad84b625c8f1"

echo ""
echo "📝 Creating route with validate-otp-request (Node.js)..."

curl -X PUT "${ADMIN_API}/routes/test-validate-otp-nodejs" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "uri": "/test/otp/send",
    "methods": ["POST"],
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "ext-plugin-pre-req": {
        "conf": [
          {"name": "validate-otp-request", "value": "{}"}
        ]
      },
      "proxy-rewrite": {
        "regex_uri": ["^/test/(.*)", "/$1"]
      }
    }
  }'

echo -e "\n\n✅ Route created!"

echo ""
echo "🧪 Testing valid contact number..."
curl -X POST "http://localhost:9080/test/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "+989123456789"}' \
  -v

echo -e "\n\n🧪 Testing invalid contact number..."
curl -X POST "http://localhost:9080/test/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "invalid"}' \
  -v

echo -e "\n\n📝 Creating route with rate-limit-by-header..."

curl -X PUT "${ADMIN_API}/routes/test-rate-limit-nodejs" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "uri": "/test/rate-limit/*",
    "methods": ["GET", "POST"],
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "ext-plugin-pre-req": {
        "conf": [
          {"name": "rate-limit-by-header", "value": "{\"header_name\":\"X-User-ID\",\"rate_limit\":3,\"window_size\":60}"}
        ]
      },
      "proxy-rewrite": {
        "regex_uri": ["^/test/rate-limit/(.*)", "/$1"]
      }
    }
  }'

echo -e "\n\n✅ Route created!"

echo ""
echo "🧪 Testing rate limiting..."
for i in {1..5}; do
  echo "Request $i:"
  curl -X GET "http://localhost:9080/test/rate-limit/headers" \
    -H "X-User-ID: test-user-123" \
    -v 2>&1 | grep -E "(HTTP|X-RateLimit)"
  echo ""
  sleep 1
done

echo ""
echo "✅ Testing completed!"

