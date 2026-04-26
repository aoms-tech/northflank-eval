# Templates, Jobs, Workflows, and Cloud Resources

## Table of Contents

- [Templates](#templates)
- [Jobs (cron and manual)](#jobs-cron-and-manual)
- [Workflows](#workflows)
- [Pipelines and preview environments](#pipelines-and-preview-environments)
- [Cloud clusters (BYOC)](#cloud-clusters-byoc)
- [Load balancers](#load-balancers)
- [Domains and subdomains](#domains-and-subdomains)
- [Registry credentials and VCS](#registry-credentials-and-vcs)
- [Projects](#projects)

## Templates

Templates are declarative JSON blueprints that idempotently provision full stacks (services, addons, secrets, etc.).

```bash
# List templates
northflank list templates -o json

# Get a template
northflank get template --template <templateId> -o json

# Create a template from a JSON file
northflank create template -f cluster-template.json

# Update a template
northflank update template --template <templateId> -f cluster-template.json

# Full replace
northflank put template --template <templateId> -f cluster-template.json

# Run (execute) a template
northflank run template --template <templateId>

# List template runs
northflank list template-runs --template <templateId> -o json

# Get a template run status
northflank get template-run --template <templateId> --templateRun <runId> -o json

# Abort a running template
northflank abort template-run --template <templateId> --templateRun <runId>

# Delete a template
northflank delete template --template <templateId>
```

**Confirm with user before deleting a template** — it cannot be recovered and removes the blueprint for provisioning the stack.

Templates are the preferred way to manage the full infrastructure stack in this repo (see `northflank/cluster-template.json`).

## Jobs (cron and manual)

```bash
# List jobs
northflank list jobs --project <projectId> -o json

# Get a job
northflank get job --project <projectId> --job <jobId> -o json

# Create a job (type determined by presence of settings.cron in payload)
northflank create job --project <projectId> -f job-def.json

# Cron job example
northflank create job --project <projectId> \
  -i '{"name":"nightly-backup","billing":{"deploymentPlan":"nf-compute-20"},"settings":{"cron":{"schedule":"0 2 * * *"}}}'

# Start a manual job run
northflank start job run --project <projectId> --job <jobId>

# List job runs
northflank get job runs --project <projectId> --job <jobId> -o json

# Get a specific run
northflank get job run --project <projectId> --job <jobId> --run <runId> -o json

# Abort a job run
northflank abort job run --project <projectId> --job <jobId>

# Update cron schedule
northflank patch job cron --project <projectId> --job <jobId> \
  -i '{"settings":{"cron":{"schedule":"0 3 * * *"}}}'

# Update job deployment settings
northflank update job deployment --project <projectId> --job <jobId> -f deploy.json
northflank update job health-checks --project <projectId> --job <jobId> -f hc.json
northflank update job runtime-environment --project <projectId> --job <jobId> -i '{"variables":{"KEY":"val"}}'

# Suspend / resume cron job
northflank suspend job --project <projectId> --job <jobId>
northflank resume job --project <projectId> --job <jobId>

# Delete a job
northflank delete job --project <projectId> --job <jobId>
```

**Confirm with user before deleting a job** — this also removes its run history.

## Workflows

Workflows are sequential or parallel pipelines of actions across services and addons.

```bash
northflank list workflows --project <projectId> -o json
northflank get workflow --project <projectId> --workflow <workflowId> -o json
northflank create workflow --project <projectId> -f workflow.json
northflank update workflow --project <projectId> --workflow <workflowId> -f workflow.json
northflank run workflow --project <projectId> --workflow <workflowId>
northflank list workflow-runs --project <projectId> -o json
northflank get workflow-run --project <projectId> --workflowRun <runId> -o json
northflank abort workflow-run --project <projectId> --workflowRun <runId>
northflank delete workflow --project <projectId> --workflow <workflowId>
```

**Confirm with user before deleting a workflow or aborting a running workflow run.**

## Pipelines and preview environments

```bash
# List pipelines
northflank list pipelines --project <projectId> -o json

# List preview blueprints
northflank list preview-blueprints --project <projectId> -o json

# Create a preview blueprint
northflank create preview-blueprint --project <projectId> -f blueprint.json

# Run a preview blueprint
northflank run preview-blueprint --project <projectId> --previewBlueprint <id>

# List active previews
northflank list blueprint-template-previews --project <projectId> -o json

# Pause/resume a preview
northflank pause blueprint-template-preview --project <projectId> --preview <previewId>
northflank resume blueprint-template-preview --project <projectId> --preview <previewId>

# Reset a preview (destructive — confirm with user)
northflank reset blueprint-template-preview --project <projectId> --preview <previewId>

# List release flow runs
northflank list release-flow-runs --project <projectId> -o json
northflank run release-flow --project <projectId> --releaseFlow <id>
northflank abort release-flow-run --project <projectId> --releaseFlowRun <runId>
```

## Cloud clusters (BYOC)

```bash
# List cloud providers
northflank list cloud providers -o json

# List clusters
northflank list cloud clusters -o json

# Get a cluster
northflank get cloud cluster --cluster <clusterId> -o json

# Create a cluster
northflank create cloud cluster -f cluster.json

# Update cluster config
northflank patch cloud cluster --cluster <clusterId> -f cluster-patch.json
northflank put cloud cluster --cluster <clusterId> -f cluster-full.json

# List cluster nodes
northflank list cloud cluster nodes --cluster <clusterId> -o json

# Node management
northflank cordon cloud cluster node --cluster <clusterId> --node <nodeId>
northflank drain cloud cluster node --cluster <clusterId> --node <nodeId>   # evicts all pods
northflank uncordon cloud cluster node --cluster <clusterId> --node <nodeId>
```

**`drain` evicts all running workloads from the node — confirm with user before executing.**

```bash
# List integrations (cloud provider credentials)
northflank list cloud integrations -o json

# Create an integration
northflank create cloud integration -f integration.json

# Delete a cluster
northflank delete cloud cluster --cluster <clusterId>
```

**Deleting a cluster destroys all nodes and running workloads. Confirm with user before executing.**

## Load balancers

```bash
northflank list load-balancers -o json
northflank get load-balancer --loadBalancer <lbId> -o json
northflank create load-balancer -f lb.json
northflank patch load-balancer --loadBalancer <lbId> -f lb-patch.json
northflank put load-balancer --loadBalancer <lbId> -f lb-full.json
northflank delete load-balancer --loadBalancer <lbId>
```

**Confirm with user before deleting a load balancer** — traffic routing will be interrupted.

## Domains and subdomains

```bash
# List domains
northflank list domains -o json

# Register a domain
northflank create domain -i '{"name":"example.com"}'

# Get DNS verification ID
northflank get dns-id --domain <domainId> -o json

# Verify a domain
northflank verify domain --domain <domainId>

# Get domain certificate
northflank get domain-certificate --domain <domainId> -o json

# Import a certificate
northflank import domain-certificate --domain <domainId> -f cert.json

# Add a subdomain
northflank add domain subdomain --domain <domainId> -i '{"subdomain":"api"}'

# List subdomains
northflank list subdomain path --domain <domainId> -o json

# Assign subdomain to a service
northflank assign subdomain service --domain <domainId> --subdomain <subdomainId> --service <serviceId>

# Verify subdomain
northflank verify subdomain --domain <domainId> --subdomain <subdomainId>

# Enable/disable CDN
northflank enable subdomain cdn --domain <domainId> --subdomain <subdomainId>
northflank disable subdomain cdn --domain <domainId> --subdomain <subdomainId>

# Delete a domain
northflank delete domain --domain <domainId>
```

**Deleting a domain removes all its subdomains and routing rules. Confirm with user before executing.**

## Registry credentials and VCS

```bash
# List registry credentials
northflank list registry-credentials -o json

# Add registry credentials
northflank add registry-credentials \
  -i '{"name":"ghcr","provider":"github","credentials":{"username":"user","password":"<token>"}}'

# List linked VCS providers
northflank list vcs -o json

# List repositories for a VCS provider
northflank list repos --vcs <vcsId> -o json

# List branches for a repo
northflank list branches --vcs <vcsId> --repo <repoId> -o json
```

## Projects

```bash
# List projects
northflank list projects -o json

# Get a project
northflank get project --project <projectId> -o json

# Create a project
northflank create project -i '{"name":"my-project","region":"us-east-1"}'

# Update a project
northflank patch project --project <projectId> -i '{"description":"updated"}'

# List available regions
northflank list regions -o json

# Delete a project
northflank delete project --project <projectId>
```

**Deleting a project removes all services, addons, secrets, and volumes inside it. Confirm with user.**
