#!/usr/bin/env bash
set -euo pipefail

EC2_IP="3.210.171.250"
KEY_FILE="ticketbox-key.pem"
REMOTE_USER="ubuntu"
REMOTE_DIR="/home/ubuntu/ticketbox-system"
ARCHIVE_PATH="/tmp/ticketbox-deploy.tar.gz"

echo "==> 1. Ensuring key permissions..."
chmod 400 "$KEY_FILE"

echo "==> 2. Packaging project files (excluding node_modules and .git)..."
tar --exclude='node_modules' \
    --exclude='.git' \
    --exclude='*.pem' \
    --exclude='.expo' \
    --exclude='coverage' \
    -czf "$ARCHIVE_PATH" .

echo "Archive created: $(du -sh "$ARCHIVE_PATH" | cut -f1)"

echo "==> 3. Uploading archive to EC2 ($EC2_IP)..."
scp -i "$KEY_FILE" -o StrictHostKeyChecking=no "$ARCHIVE_PATH" "$REMOTE_USER@$EC2_IP:/home/ubuntu/"

echo "==> 4. Extracting files on EC2..."
ssh -i "$KEY_FILE" -o StrictHostKeyChecking=no "$REMOTE_USER@$EC2_IP" "bash -s" << 'EOF'
set -euo pipefail
mkdir -p /home/ubuntu/ticketbox-system
tar -xzf /home/ubuntu/ticketbox-deploy.tar.gz -C /home/ubuntu/ticketbox-system
rm -f /home/ubuntu/ticketbox-deploy.tar.gz
EOF

echo "==> 5. Setting up production .env on EC2..."
scp -i "$KEY_FILE" -o StrictHostKeyChecking=no .env.production "$REMOTE_USER@$EC2_IP:$REMOTE_DIR/.env"

echo "==> 6. Deploying on EC2..."
ssh -i "$KEY_FILE" -o StrictHostKeyChecking=no "$REMOTE_USER@$EC2_IP" "bash -s" << 'EOF'
set -euo pipefail
cd /home/ubuntu/ticketbox-system

echo "Pulling base images..."
docker pull redis:7-alpine
docker pull postgres:16-alpine
docker pull nginx:alpine

echo "Building backend Docker image..."
docker compose -f docker-compose.prod.yml build

echo "Pruning build cache to reclaim disk space..."
docker builder prune -a -f

echo "Starting Postgres & Redis..."
docker compose -f docker-compose.prod.yml up -d postgres redis

echo "Waiting for Postgres to become healthy..."
until docker exec ticketbox-postgres pg_isready -U ticketbox -d ticketbox >/dev/null 2>&1; do
  echo "Postgres is starting up..."
  sleep 3
done
echo "Postgres is ready!"

echo "Running Prisma migrations..."
docker compose -f docker-compose.prod.yml run --rm api npx prisma migrate deploy

echo "Seeding initial demo data..."
docker compose -f docker-compose.prod.yml run --rm api npm run db:seed

echo "Starting all services (API, Worker, Nginx)..."
docker compose -f docker-compose.prod.yml up -d api worker nginx

echo "Docker containers status:"
docker compose -f docker-compose.prod.yml ps

echo "Disk usage after deployment:"
df -h /
EOF

echo "==> Testing Health API endpoint..."
sleep 5
curl -i "http://$EC2_IP/api/health"
