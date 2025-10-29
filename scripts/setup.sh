#!/bin/bash

set -e

echo "================================"
echo "  APISIX Setup Script"
echo "================================"
echo ""

echo "📁 Creating required directories..."
mkdir -p apisix_log
mkdir -p backups
echo "✓ Directories created"

echo ""
echo "🔐 Checking security configurations..."

ADMIN_KEY=$(grep -A1 "name: admin" apisix_conf/config.yaml | grep "key:" | awk '{print $2}')
if [ "$ADMIN_KEY" == "edd1c9f034335f136f87ad84b625c8f1" ]; then
  echo "⚠️  WARNING: Using default admin key! Please change it in production."
else
  echo "✓ Admin key is customized"
fi

DASHBOARD_PASS=$(grep -A1 "username: admin" dashboard_conf/conf.yaml | grep "password:" | awk '{print $2}')
if [ "$DASHBOARD_PASS" == "admin" ]; then
  echo "⚠️  WARNING: Using default dashboard password! Please change it."
else
  echo "✓ Dashboard password is customized"
fi

echo ""
echo "🔧 Making scripts executable..."
chmod +x scripts/*.sh
echo "✓ Scripts are executable"

echo ""
echo "🐳 Checking Docker..."
if ! command -v docker &> /dev/null; then
  echo "❌ Docker is not installed!"
  exit 1
fi
echo "✓ Docker is installed"

if ! command -v docker-compose &> /dev/null; then
  echo "❌ Docker Compose is not installed!"
  exit 1
fi
echo "✓ Docker Compose is installed"

echo ""
echo "📦 Pulling Docker images..."
docker-compose pull

echo ""
echo "🚀 Starting services..."
docker-compose up -d

echo ""
echo "⏳ Waiting for services to be ready..."
sleep 15

echo ""
echo "🔍 Checking service health..."

APISIX_HEALTH=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:9091/apisix/admin/routes -H "X-API-KEY: edd1c9f034335f136f87ad84b625c8f1")
if [ "$APISIX_HEALTH" == "200" ]; then
  echo "✓ APISIX is healthy"
else
  echo "⚠️  APISIX might not be ready yet (HTTP $APISIX_HEALTH)"
fi

DASHBOARD_HEALTH=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:9000)
if [ "$DASHBOARD_HEALTH" == "200" ]; then
  echo "✓ Dashboard is accessible"
else
  echo "⚠️  Dashboard might not be ready yet (HTTP $DASHBOARD_HEALTH)"
fi

echo ""
echo "================================"
echo "  ✨ Setup Complete!"
echo "================================"
echo ""
echo "📝 Next Steps:"
echo ""
echo "1. Access the Dashboard:"
echo "   URL: http://localhost:9000"
echo "   Username: admin"
echo "   Password: admin"
echo ""
echo "2. Test the API Gateway:"
echo "   curl http://localhost:9080/"
echo ""
echo "3. Create sample routes:"
echo "   ./scripts/create-sample-routes.sh"
echo ""
echo "4. Monitor the system:"
echo "   ./scripts/monitor.sh"
echo ""
echo "5. View logs:"
echo "   docker-compose logs -f"
echo ""
echo "⚠️  IMPORTANT: Change default passwords before production use!"
echo ""

