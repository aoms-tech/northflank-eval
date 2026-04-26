# Templates, Jobs, Workflows, and Cloud Resources

> **Northflank docs:** [llms.txt](https://northflank.com/docs/llms.txt). [Infrastructure as code / templates](https://northflank.com/docs/v1/application/infrastructure-as-code/infrastructure-as-code.md), [Use the CLI](https://northflank.com/docs/v1/api/use-the-cli.md), [BYOC](https://northflank.com/docs/v1/application/bring-your-own-cloud/use-other-cloud-providers-with-northflank.md). This file matches **northflank CLI 0.11.x**; run `-h` on a subcommand if a flag name differs slightly.

## Table of Contents

- [Templates](#templates)
- [Jobs (cron and manual)](#jobs-cron-and-manual)
- [Workflows](#workflows)
- [Pipelines and preview environments](#pipelines-and-preview-environments)
- [AI models (LLM deployments)](#ai-models-llm-deployments)
- [External addons](#external-addons)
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
northflank get template-run --template <templateId> --templateRunId <runId> -o json

# Abort a running template
northflank abort template-run --template <templateId> --templateRunId <runId>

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
northflank abort job run \
  --project <projectId> --job <jobId> --run <runId>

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
northflank list workflow-runs --project <projectId> --workflow <workflowId> -o json
northflank get workflow-run --project <projectId> --workflow <workflowId> --run <runId> -o json
northflank abort workflow-run --project <projectId> --workflow <workflowId> --run <runId>
northflank delete workflow --project <projectId> --workflow <workflowId>
```

**Confirm with user before deleting a workflow or aborting a running workflow run.**

## Pipelines and preview environments

Pipelines, release flows, and preview *templates* are documented under [Pipelines](https://northflank.com/docs/v1/api/project/pipelines/list-pipelines.md). Preview *blueprints* are a separate project resource ([Preview blueprints](https://northflank.com/docs/v1/api/project/preview-blueprints/list-preview-blueprints.md)).

```bash
# Pipelines
northflank list pipelines --project <projectId> -o json
northflank get pipeline --project <projectId> --pipeline <pipelineId> -o json

# Release flow (per pipeline + stage; stage names match your pipeline config)
northflank get release-flow --project <projectId> --pipeline <pipelineId> --stage <stage>
northflank list release-flow-runs --project <projectId> --pipeline <pipelineId> --stage <stage> -o json
northflank run release-flow --project <projectId> --pipeline <pipelineId> --stage <stage> -f args.json
northflank get release-flow-run --project <projectId> --pipeline <pipelineId> --stage <stage> --run <runId> -o json
northflank abort release-flow-run --project <projectId> --pipeline <pipelineId> --stage <stage> --run <runId>

# Pipeline preview *template* (not preview blueprint) — e.g. PR previews
northflank get preview-template --project <projectId> --pipeline <pipelineId> -o json
northflank list pipeline-template-previews --project <projectId> --pipeline <pipelineId> -o json
northflank list preview-template-runs --project <projectId> --pipeline <pipelineId> -o json

# Preview *blueprints* (IaC-style previews)
northflank list preview-blueprints --project <projectId> -o json
northflank get preview-blueprint --project <projectId> --previewBlueprintId <id> -o json
northflank create preview-blueprint --project <projectId> -f blueprint.json
northflank run preview-blueprint --project <projectId> --previewBlueprintId <id> -f run-args.json
northflank list preview-blueprint-runs --project <projectId> --previewBlueprintId <id> -o json
northflank get preview-blueprint-run \
  --project <projectId> --previewBlueprintId <id> --run <runId> -o json
northflank list blueprint-template-previews --project <projectId> -o json
northflank pause blueprint-template-preview \
  --project <projectId> --previewBlueprintId <blueprintId> --previewId <previewId>
northflank resume blueprint-template-preview \
  --project <projectId> --previewBlueprintId <blueprintId> --previewId <previewId>
northflank reset blueprint-template-preview \
  --project <projectId> --previewBlueprintId <blueprintId> --previewId <previewId> -f reset.json

# Delete helpers (previews, blueprints) — see `northflank delete -h` for
# `pipeline-template-preview` vs `preview-blueprint` vs `blueprint-template-preview`
```

For pipeline-template-driven preview environments, use `delete pipeline-template-preview` (see `northflank delete -h`) when the UI/docs refer to that flow.

## AI models (LLM deployments)

API: [list AI models](https://northflank.com/docs/v1/api/project/ai-models/list-ai-models.md) (and sibling pages in the `project/ai-models` API section). For product context, start from the [Application docs index](https://northflank.com/docs/llms.txt).

```bash
northflank list llm-model-deployments --project <projectId> -o json
northflank create llm-model-deployment --project <projectId> -f model.json
northflank get llm-model-deployment --project <projectId> --llmModelDeploymentId <modelId> -o json
northflank delete llm-model-deployment --project <projectId> --llmModelDeploymentId <modelId>
```

Updates use the [update AI model](https://northflank.com/docs/v1/api/project/ai-models/update-ai-model.md) HTTP API (this CLI build has create/get/delete for AI models, not `patch`/`put` under `northflank patch` / `put`).

## External addons

[Application: external / managed resources](https://northflank.com/docs/v1/application/databases-and-persistence/create-a-managed-external-addon.md) · API: [list external addons](https://northflank.com/docs/v1/api/project/external-addons/list-external-addons.md).

```bash
northflank list external-addons --project <projectId> -o json
northflank get external-addon --project <projectId> --externalAddonId <id> -o json
northflank create external-addon --project <projectId> -f external-addon.json
northflank update external-addon --project <projectId> --externalAddonId <id> -f patch.json
northflank delete external-addon --project <projectId> --externalAddonId <id>
```

## Cloud clusters (BYOC)

[Use other cloud providers with Northflank](https://northflank.com/docs/v1/application/bring-your-own-cloud/use-other-cloud-providers-with-northflank.md) · API: [list clusters](https://northflank.com/docs/v1/api/team/cloud-providers/list-clusters.md).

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

[Application: Domains on Northflank](https://northflank.com/docs/v1/application/domains/domains-on-northflank.md) · API: [list domains](https://northflank.com/docs/v1/api/team/domains/list-domains.md). Most flags below use the **domain name** (e.g. `example.com`) and **subdomain label** (e.g. `api`), not Northflank internal IDs.

```bash
# List and inspect domains
northflank list domains -o json
northflank get domain --domain example.com -o json

# Register a new domain
northflank create domain -i '{"name":"example.com"}'

# Per-account host suffix used in Northflank-generated hostnames (no --domain)
northflank get dns-id -o json

# DNS verification
northflank verify domain --domain example.com

# TLS / custom certificates
northflank get domain-certificate --domain example.com -o json
northflank import domain-certificate --domain example.com -f cert-bundle.json

# Add a subdomain (app.example.com) — use -i or -f with payload from API docs
northflank add domain subdomain --domain example.com -f subdomain.json

# Subdomain details and path-based routing
northflank get subdomain --domain example.com --subdomain api -o json
northflank list subdomain path --domain example.com --subdomain api -o json

# Point subdomain at a service port (payload often includes service + port; see API)
northflank assign subdomain service --domain example.com --subdomain api -f assign.json
northflank verify subdomain --domain example.com --subdomain api

# CDN on a subdomain
northflank enable subdomain cdn --domain example.com --subdomain api
northflank disable subdomain cdn --domain example.com --subdomain api

# Remove a domain (all subdomains go with it)
northflank delete domain --domain example.com
```

**Deleting a domain removes its subdomains and routing. Confirm with the user before executing.**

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

# Create or full replace
northflank put project -f project.json

# Update a project (partial)
northflank patch project --project <projectId> -i '{"description":"updated"}'

# List available regions
northflank list regions -o json

# Delete a project
northflank delete project --project <projectId>
```

**Deleting a project removes all services, addons, secrets, and volumes inside it. Confirm with user.**
