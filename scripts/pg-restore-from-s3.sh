#!/bin/sh
# Restore a pgvector database from a timestamped dump in S3.
# Intended to run in a Init Job within a preview environment.
# Pulls the latest.dump symlink/copy from S3, or falls back to the most recent dated backup.
#
# Env (injected by Northflank SecretGroup):
#   DATABASE_URL          — PostgreSQL connection URI (e.g., postgresql://user:pass@host:5432/db)
#   S3_ENDPOINT_URL       — MinIO or S3 endpoint (e.g., https://minio.example.com:9000)
#   S3_BACKUP_BUCKET      — S3 bucket name (e.g., openwebui)
#   S3_BACKUP_PREFIX      — S3 key prefix (e.g., backups/pgvector)
#   AWS_ACCESS_KEY_ID     — S3 credentials
#   AWS_SECRET_ACCESS_KEY — S3 credentials
#   AWS_DEFAULT_REGION    — Region (e.g., us-east-1)

set -e

# Require DATABASE_URL to be set
if [ -z "$DATABASE_URL" ]; then
  echo "error: DATABASE_URL is not set" >&2
  exit 1
fi

# Install dependencies
echo "Installing pg_restore and aws-cli..."
apk add --no-cache postgresql16-client aws-cli ca-certificates >/dev/null

# Download latest dump
echo "Downloading latest pgvector backup from S3..."
BACKUP_KEY="s3://${S3_BACKUP_BUCKET}/${S3_BACKUP_PREFIX}/latest.dump"
if ! aws --endpoint-url "$S3_ENDPOINT_URL" s3 cp "$BACKUP_KEY" /tmp/latest.dump 2>/dev/null; then
  echo "latest.dump not found; falling back to most recent dated backup..."
  LATEST_KEY=$(
    aws --endpoint-url "$S3_ENDPOINT_URL" s3 ls "s3://${S3_BACKUP_BUCKET}/${S3_BACKUP_PREFIX}/" \
      | sort \
      | tail -1 \
      | awk "{print \"s3://${S3_BACKUP_BUCKET}/${S3_BACKUP_PREFIX}/\" \$4}"
  )
  if [ -z "$LATEST_KEY" ]; then
    echo "error: no backups found in s3://${S3_BACKUP_BUCKET}/${S3_BACKUP_PREFIX}/" >&2
    exit 1
  fi
  echo "Found backup: $LATEST_KEY"
  aws --endpoint-url "$S3_ENDPOINT_URL" s3 cp "$LATEST_KEY" /tmp/latest.dump
fi

# Restore database
echo "Restoring pgvector database from /tmp/latest.dump..."
pg_restore --clean --if-exists --no-owner -d "$DATABASE_URL" /tmp/latest.dump

echo "Restore complete."
exit 0
