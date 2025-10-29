#!/bin/bash

GATEWAY_URL="http://localhost:9080"
ROUTE_URI="/test/get"
CONCURRENT_USERS=100
DURATION=30

echo "================================"
echo "  APISIX Performance Test"
echo "================================"
echo ""

if ! command -v ab &> /dev/null; then
  echo "❌ Apache Bench (ab) is not installed!"
  echo "   Install it with: brew install httpd (macOS) or apt-get install apache2-utils (Linux)"
  exit 1
fi

echo "Creating test route..."
curl -s -X PUT http://localhost:9091/apisix/admin/routes/test-route \
  -H 'X-API-KEY: edd1c9f034335f136f87ad84b625c8f1' \
  -H 'Content-Type: application/json' \
  -d '{
    "uri": "/test/*",
    "upstream": {
      "type": "roundrobin",
      "nodes": {
        "httpbin.org:80": 1
      }
    },
    "plugins": {
      "proxy-rewrite": {
        "regex_uri": ["^/test/(.*)", "/$1"]
      }
    }
  }' > /dev/null

echo "✓ Test route created"
echo ""

sleep 2

echo "Running performance test..."
echo "URL: ${GATEWAY_URL}${ROUTE_URI}"
echo "Concurrent Users: ${CONCURRENT_USERS}"
echo "Duration: ${DURATION}s"
echo ""

TOTAL_REQUESTS=$((CONCURRENT_USERS * DURATION))

ab -n ${TOTAL_REQUESTS} \
   -c ${CONCURRENT_USERS} \
   -t ${DURATION} \
   -g performance_results.tsv \
   "${GATEWAY_URL}${ROUTE_URI}"

echo ""
echo "✓ Test completed!"
echo ""
echo "Results saved to: performance_results.tsv"
echo ""

if command -v gnuplot &> /dev/null; then
  echo "Generating response time graph..."
  
  gnuplot << EOF
set terminal png size 1024,768
set output "performance_graph.png"
set title "APISIX Performance Test - Response Times"
set xlabel "Request Number"
set ylabel "Response Time (ms)"
set grid
plot "performance_results.tsv" using 10 with lines title "Response Time"
EOF
  
  echo "✓ Graph saved to: performance_graph.png"
else
  echo "Install gnuplot to generate graphs: brew install gnuplot"
fi

