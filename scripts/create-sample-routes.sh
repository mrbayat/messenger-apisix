#!/bin/bash

ADMIN_API="http://localhost:9091/apisix/admin"
API_KEY="edd1c9f034335f136f87ad84b625c8f1"

echo "Creating sample routes..."

echo -e "\n1. Creating basic HTTP route..."
curl -X PUT "${ADMIN_API}/routes/1" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "httpbin-basic",
    "uri": "/httpbin/*",
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "proxy-rewrite": {
        "regex_uri": ["^/httpbin/(.*)", "/$1"]
      }
    }
  }'

echo -e "\n\n2. Creating route with rate limiting..."
curl -X PUT "${ADMIN_API}/routes/2" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "rate-limited-api",
    "uri": "/api/v1/*",
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "limit-req": {
        "rate": 10,
        "burst": 5,
        "key": "remote_addr",
        "rejected_code": 429
      },
      "proxy-rewrite": {
        "regex_uri": ["^/api/v1/(.*)", "/$1"]
      }
    }
  }'

echo -e "\n\n3. Creating route with CORS..."
curl -X PUT "${ADMIN_API}/routes/3" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "cors-enabled-api",
    "uri": "/cors/*",
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "cors": {
        "allow_origins": "*",
        "allow_methods": "GET,POST,PUT,DELETE,OPTIONS",
        "allow_headers": "Content-Type,Authorization",
        "max_age": 3600
      },
      "proxy-rewrite": {
        "regex_uri": ["^/cors/(.*)", "/$1"]
      }
    }
  }'

echo -e "\n\n4. Creating route with JWT authentication..."
curl -X PUT "${ADMIN_API}/routes/4" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "jwt-protected-api",
    "uri": "/secure/*",
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "jwt-auth": {},
      "proxy-rewrite": {
        "regex_uri": ["^/secure/(.*)", "/$1"]
      }
    }
  }'

echo -e "\n\n5. Creating consumer for JWT..."
curl -X PUT "${ADMIN_API}/consumers/test-user" \
  -H "X-API-KEY: ${API_KEY}" \
  -H 'Content-Type: application/json' \
  -d '{
    "username": "test-user",
    "plugins": {
      "jwt-auth": {
        "key": "user-key",
        "secret": "my-secret-key",
        "algorithm": "HS256"
      }
    }
  }'

echo -e "\n\n✓ Sample routes created successfully!"
echo -e "\nTest the routes:"
echo "  curl http://localhost:9080/httpbin/get"
echo "  curl http://localhost:9080/api/v1/get"
echo "  curl http://localhost:9080/cors/get"

