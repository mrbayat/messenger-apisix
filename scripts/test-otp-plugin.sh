#!/bin/bash

set -e

ADMIN_API="http://localhost:9091/apisix/admin"
API_KEY="edd1c9f034335f136f87ad84b625c8f1"
ROUTE_NAME="otp-test-route"

echo "=========================================="
echo "  Testing validate-otp-request Plugin"
echo "=========================================="
echo ""

# 1. Check if plugin is loaded
echo "📋 Checking if plugin is loaded..."
if curl -s -H "X-API-KEY: ${API_KEY}" \
  "http://localhost:9091/apisix/admin/plugins/list" | \
  python3 -c "import sys, json; data=json.load(sys.stdin); print('✅ Plugin loaded' if 'validate-otp-request' in data else '❌ Plugin not found')"; then
  echo "✅ Plugin is loaded"
else
  echo "❌ Plugin is not loaded"
  exit 1
fi

echo ""

# 2. Create or update route
echo "🔧 Creating/Updating route..."
curl -X PUT "${ADMIN_API}/routes/${ROUTE_NAME}" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "otp-test-route",
    "desc": "Test route for validate-otp-request plugin",
    "uri": "/api/auth/v1/otp/send",
    "methods": ["POST"],
    "plugins": {
      "validate-otp-request": {},
      "cors": {
        "allow_origins": "*",
        "allow_methods": "POST, OPTIONS",
        "allow_headers": "Content-Type"
      }
    },
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    }
  }' > /dev/null 2>&1

if [ $? -eq 0 ]; then
  echo "✅ Route created/updated successfully"
else
  echo "❌ Failed to create route"
  exit 1
fi

echo ""
echo "⏳ Waiting for route to be active..."
sleep 2

echo ""
echo "=========================================="
echo "  Testing Scenarios"
echo "=========================================="
echo ""

# Test 1: Valid contact number
echo "🧪 Test 1: Valid contact number (+989123456789)"
echo "   Expected: 200 OK or 502 (if upstream unavailable)"
RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "+989123456789"}')
HTTP_CODE=$(echo "$RESPONSE" | tail -1)
BODY=$(echo "$RESPONSE" | head -1)

if [ "$HTTP_CODE" == "502" ] || [ "$HTTP_CODE" == "200" ]; then
  echo "   ✅ PASS: HTTP $HTTP_CODE (Plugin allowed request)"
else
  echo "   ❌ FAIL: HTTP $HTTP_CODE (Unexpected response)"
fi
echo "   Response: $BODY"
echo ""

# Test 2: Invalid contact number
echo "🧪 Test 2: Invalid contact number (invalid)"
echo "   Expected: 400 Bad Request with error message"
RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "invalid"}')
HTTP_CODE=$(echo "$RESPONSE" | tail -1)
BODY=$(echo "$RESPONSE" | head -1)

if [ "$HTTP_CODE" == "400" ]; then
  echo "   ✅ PASS: HTTP $HTTP_CODE (Plugin rejected invalid contact)"
else
  echo "   ❌ FAIL: HTTP $HTTP_CODE (Expected 400)"
fi
echo "   Response: $BODY"
echo ""

# Test 3: Missing contact field
echo "🧪 Test 3: Missing contact field"
echo "   Expected: 400 Bad Request"
RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"other_field": "value"}')
HTTP_CODE=$(echo "$RESPONSE" | tail -1)
BODY=$(echo "$RESPONSE" | head -1)

if [ "$HTTP_CODE" == "400" ]; then
  echo "   ✅ PASS: HTTP $HTTP_CODE"
else
  echo "   ❌ FAIL: HTTP $HTTP_CODE (Expected 400)"
fi
echo "   Response: $BODY"
echo ""

# Test 4: Too short contact number
echo "🧪 Test 4: Contact number too short (123)"
echo "   Expected: 400 Bad Request"
RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{"contact": "123"}')
HTTP_CODE=$(echo "$RESPONSE" | tail -1)

if [ "$HTTP_CODE" == "400" ]; then
  echo "   ✅ PASS: HTTP $HTTP_CODE"
else
  echo "   ❌ FAIL: HTTP $HTTP_CODE (Expected 400)"
fi
echo ""

# Test 5: GET request (should not trigger plugin)
echo "🧪 Test 5: GET request (should not trigger validation)"
echo "   Expected: 404 or proxy to upstream"
RESPONSE=$(curl -s -w "\n%{http_code}" -X GET "http://localhost:9080/api/auth/v1/otp/send?contact=invalid")
HTTP_CODE=$(echo "$RESPONSE" | tail -1)

if [ "$HTTP_CODE" != "400" ]; then
  echo "   ✅ PASS: HTTP $HTTP_CODE (Plugin did not block GET)"
else
  echo "   ❌ FAIL: Plugin incorrectly blocked GET request"
fi
echo ""

# Test 6: Empty body
echo "🧪 Test 6: Empty body"
echo "   Expected: 400 Bad Request"
RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "http://localhost:9080/api/auth/v1/otp/send" \
  -H "Content-Type: application/json" \
  -d '{}')
HTTP_CODE=$(echo "$RESPONSE" | tail -1)

if [ "$HTTP_CODE" == "400" ]; then
  echo "   ✅ PASS: HTTP $HTTP_CODE"
else
  echo "   ❌ FAIL: HTTP $HTTP_CODE (Expected 400)"
fi
echo ""

echo "=========================================="
echo "  Cleanup"
echo "=========================================="
echo ""

read -p "Do you want to delete the test route? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
  curl -X DELETE "${ADMIN_API}/routes/${ROUTE_NAME}" \
    -H "X-API-KEY: ${API_KEY}" > /dev/null 2>&1
  echo "✅ Test route deleted"
else
  echo "ℹ️  Test route kept: ${ROUTE_NAME}"
  echo "   You can delete it with:"
  echo "   curl -X DELETE \"${ADMIN_API}/routes/${ROUTE_NAME}\" \\"
  echo "     -H \"X-API-KEY: ${API_KEY}\""
fi

echo ""
echo "=========================================="
echo "  Testing Complete!"
echo "=========================================="

