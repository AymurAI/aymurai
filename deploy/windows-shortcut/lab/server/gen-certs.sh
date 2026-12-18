#!/usr/bin/env bash
# Genera una CA de laboratorio y un certificado para aymurai.lab.test.
# La CA se instala en las PC cliente del laboratorio (client-join.ps1), igual que
# en producción la CA interna del PJCABA debe ser de confianza en las terminales.
set -euo pipefail
cd "$(dirname "$0")"
host="${LAB_APP_HOST:-aymurai.lab.test}"
mkdir -p certs && cd certs
[[ -f ca.key ]] || openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
  -keyout ca.key -out ca.crt -subj "/CN=AymurAI Lab CA"
openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj "/CN=$host"
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
  -out server.crt -extfile <(printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\n' "$host")
rm -f server.csr
echo "Certificados en $(pwd): ca.crt (CA de laboratorio), server.crt/server.key ($host)"
