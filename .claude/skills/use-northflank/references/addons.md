# Addons Reference

> **Northflank docs:** [llms.txt](https://northflank.com/docs/llms.txt). Application: [Deploy a database](https://northflank.com/docs/v1/application/databases-and-persistence/deploy-a-database.md), [Backup, restore, import](https://northflank.com/docs/v1/application/databases-and-persistence/backup-restore-and-import-data.md). API: [project addons](https://northflank.com/docs/v1/api/project/addons/get-addon.md) (see related endpoints in the docs sidebar).

## Table of Contents

- [Create an addon](#create-an-addon)
- [List and inspect](#list-and-inspect)
- [Update and patch](#update-and-patch)
- [Credentials](#credentials)
- [Backup and restore](#backup-and-restore)
- [Addon lifecycle](#addon-lifecycle)
- [Delete an addon](#delete-an-addon)

## Create an addon

```bash
northflank create addon \
  --project <projectId> \
  -i '{"name":"my-postgres","type":"postgresql","typeVersion":"14","billing":{"deploymentPlan":"nf-compute-20"}}'
```

Key JSON fields:

```json
{
  "name": "my-postgres",
  "type": "postgresql",
  "typeVersion": "14",
  "billing": { "deploymentPlan": "nf-compute-20" },
  "tlsEnabled": true,
  "storageClass": "ssd",
  "storage": 4096,
  "replicas": 1
}
```

Common `type` values: `postgresql`, `redis`, `mongodb`, `mysql`, `mariadb`, `rabbitmq`, `kafka`, `minio` (use `northflank get addon types` for the current catalog).

## List and inspect

```bash
northflank list addons --project <projectId> -o json
northflank get addon --project <projectId> --addon <addonId> -o json
northflank get addon types -o json          # list all available addon types
northflank get addon version --project <projectId> --addon <addonId> -o json
northflank get addon containers --project <projectId> --addon <addonId> -o json
northflank get addon logs --project <projectId> --addon <addonId> -f    # tail logs
northflank get addon metrics --project <projectId> --addon <addonId> -o json
```

## Update and patch

```bash
# Partial update (PATCH)
northflank patch addon --project <projectId> --addon <addonId> -i '{"replicas":2}'

# Full replace (PUT)
northflank put addon --project <projectId> --addon <addonId> -f addon-spec.json

# Upgrade addon version
northflank update addon version \
  --project <projectId> --addon <addonId> \
  -i '{"typeVersion":"15"}'

# Update network settings
northflank update addon network-settings \
  --project <projectId> --addon <addonId> \
  -f network.json

# Update security settings
northflank update addon security \
  --project <projectId> --addon <addonId> \
  -f security.json
```

## Credentials

```bash
# Get connection credentials
northflank get addon credentials \
  --project <projectId> --addon <addonId> -o json
```

The credentials response includes connection strings, host, port, username, and password.

## Backup and restore

```bash
# Trigger a manual backup
northflank backup addon --project <projectId> --addon <addonId>

# List backups
northflank get addon backups --project <projectId> --addon <addonId> -o json

# Get a specific backup
northflank get addon backup --project <projectId> --addon <addonId> --backup <backupId> -o json

# Temporary download link for a backup artifact
northflank get addon backup download --project <projectId> --addon <addonId> --backup <backupId> -o json

# Create a backup schedule
northflank create addon backup-schedule \
  --project <projectId> --addon <addonId> \
  -i '{"schedule":"0 2 * * *","retentionDays":7}'

# List backup schedules
northflank get addon backup-schedules --project <projectId> --addon <addonId> -o json

# Delete a backup schedule
northflank delete addon backup-schedule \
  --project <projectId> --addon <addonId> --backupSchedule <scheduleId>

# Restore from backup
northflank restore addon backup \
  --project <projectId> --addon <addonId> \
  -i '{"backupId":"<backupId>"}'

# Import (upload) a backup file
northflank import addon backup \
  --project <projectId> --addon <addonId> \
  -f backup.dump

# List restores
northflank get addon restores --project <projectId> --addon <addonId> -o json

# List restores for a specific backup
northflank get addon backup restores --project <projectId> --addon <addonId> --backup <backupId> -o json

# Abort a running backup or restore
northflank abort addon backup --project <projectId> --addon <addonId>
northflank abort addon restore --project <projectId> --addon <addonId>

# Retain a backup (prevent auto-deletion)
northflank retain addon backup \
  --project <projectId> --addon <addonId> --backup <backupId>

# Delete a backup
northflank delete backup --project <projectId> --addon <addonId> --backup <backupId>
```

## Addon lifecycle

```bash
northflank pause addon --project <projectId> --addon <addonId>
northflank resume addon --project <projectId> --addon <addonId>
northflank restart addon --project <projectId> --addon <addonId>
northflank scale addon --project <projectId> --addon <addonId> -i '{"replicas":2}'
northflank reset addon --project <projectId> --addon <addonId>   # factory reset
```

## Delete an addon

```bash
northflank delete addon --project <projectId> --addon <addonId>
```

**Destructive — deletes all data. Confirm with user before executing.**
