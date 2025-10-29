#!/bin/bash

SSL_DIR="./ssl"
mkdir -p "${SSL_DIR}"

echo "Generating self-signed SSL certificate..."

openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout "${SSL_DIR}/server.key" \
  -out "${SSL_DIR}/server.crt" \
  -subj "/C=IR/ST=Tehran/L=Tehran/O=APISIX/OU=IT/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,DNS:*.localhost,IP:127.0.0.1"

echo "Generating Diffie-Hellman parameters..."
openssl dhparam -out "${SSL_DIR}/dhparam.pem" 2048

chmod 600 "${SSL_DIR}/server.key"
chmod 644 "${SSL_DIR}/server.crt"
chmod 644 "${SSL_DIR}/dhparam.pem"

echo "✓ SSL certificates generated in ${SSL_DIR}/"
echo ""
echo "Files created:"
echo "  - ${SSL_DIR}/server.key (Private Key)"
echo "  - ${SSL_DIR}/server.crt (Certificate)"
echo "  - ${SSL_DIR}/dhparam.pem (DH Parameters)"
echo ""
echo "⚠️  These are self-signed certificates for development/testing only!"
echo "    For production, use proper SSL certificates from a trusted CA."

