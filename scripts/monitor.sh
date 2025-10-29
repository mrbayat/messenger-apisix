#!/bin/bash

ADMIN_API="http://localhost:9091/apisix/admin"
API_KEY="edd1c9f034335f136f87ad84b625c8f1"

clear

echo "================================"
echo "   APISIX Monitoring Dashboard"
echo "================================"
echo ""

echo "📊 Service Status:"
echo "-------------------"
docker-compose ps

echo ""
echo "📈 APISIX Stats:"
echo "-------------------"
curl -s "${ADMIN_API}/routes" -H "X-API-KEY: ${API_KEY}" | \
  grep -o '"id"' | wc -l | xargs echo "Total Routes:"

curl -s "${ADMIN_API}/upstreams" -H "X-API-KEY: ${API_KEY}" | \
  grep -o '"id"' | wc -l | xargs echo "Total Upstreams:"

curl -s "${ADMIN_API}/services" -H "X-API-KEY: ${API_KEY}" | \
  grep -o '"id"' | wc -l | xargs echo "Total Services:"

curl -s "${ADMIN_API}/consumers" -H "X-API-KEY: ${API_KEY}" | \
  grep -o '"username"' | wc -l | xargs echo "Total Consumers:"

echo ""
echo "💾 etcd Status:"
echo "-------------------"
docker exec apisix-etcd etcdctl endpoint status --write-out=table

echo ""
echo "🔍 Recent Access Logs (Last 10):"
echo "-------------------"
if [ -f "./apisix_log/access.log" ]; then
  tail -n 10 ./apisix_log/access.log
else
  echo "No access logs found yet"
fi

echo ""
echo "⚠️  Recent Errors (Last 5):"
echo "-------------------"
if [ -f "./apisix_log/error.log" ]; then
  tail -n 5 ./apisix_log/error.log
else
  echo "No error logs found"
fi

echo ""
echo "🔗 Quick Links:"
echo "-------------------"
echo "  Dashboard: http://localhost:9000"
echo "  Admin API: http://localhost:9091"
echo "  Gateway: http://localhost:9080"
echo "  Prometheus Metrics: http://localhost:9091/apisix/prometheus/metrics"

