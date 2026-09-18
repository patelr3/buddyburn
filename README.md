# buddyburn
An app that motivates buddies to burn calories!

## Development

```bash
yarn install
yarn dev:web    # Next.js at http://localhost:3000
yarn dev:api    # Express API at http://localhost:3001
```

## Quality checks

```bash
yarn typecheck          # Typecheck all packages
yarn workspace api test # Run API tests (uses vi.mock — no emulators needed)
```

## Local testing with Firebase emulators

The API tests use `vi.mock` by default and require no external services. For full integration tests against local emulators:

**Prerequisites:** [Firebase CLI](https://firebase.google.com/docs/cli) and Java 11+ installed.

```bash
# 1. Start emulators (Auth on :9099, Firestore on :8080, UI on :4000)
firebase emulators:start --only auth,firestore

# 2. Run tests against the emulators
FIREBASE_AUTH_EMULATOR_HOST=localhost:9099 \
FIRESTORE_EMULATOR_HOST=localhost:8080 \
FIREBASE_PROJECT_ID=burnbuddy-test \
yarn workspace api test
```

See `.env.test` for all required environment variables. The emulator configuration lives in `firebase.json`.

The test helper in `packages/shared/src/testing/emulators.ts` initializes firebase-admin against the running emulators when `FIREBASE_AUTH_EMULATOR_HOST` and `FIRESTORE_EMULATOR_HOST` are set; it is a no-op otherwise.

## CI/CD

Production is the only deployment target. The Terraform release path checks the
application and infrastructure, rebuilds **both** web and API images in parallel,
plans the production changes, automatically applies that saved plan, and runs
non-destructive smoke checks. Routine releases do not require manual approval.
Production deployments are serialized; an in-progress apply is never cancelled
by a newer release.

**Migration status:** adding Terraform configuration does not import Azure
resources or constitute a successful cutover. Automatic Terraform deployment is
disabled until the one-time adoption procedure below has been reviewed and
completed. Keep the repository variable `TERRAFORM_PRODUCTION_READY` unset or
`false` until then. The legacy web/API workflows remain available only before
cutover; once the variable is `true`, Terraform is the deployment writer.

Beta retirement is deliberately deferred. Do not delete beta Azure resources,
DNS records, or Firebase services during this migration. Production historically
shares a Firebase project named `buddyburn-beta`; its name does **not** make it
safe to delete. Local development and emulators are unchanged.

### Infrastructure ownership

- `infra/terraform`: one production root and one remote state, not a workspace
  per environment. Adopts the existing application infrastructure.
- `infra/bootstrap`: independently provisions a private remote-state backend,
  with recovery protection and access via Microsoft Entra ID.
- The existing resource group, container registry, and Key Vault are referenced
  rather than owned by the application stack. Firebase and Cloudflare DNS remain
  outside its ownership.
- Application secrets stay in Key Vault. Container Apps use managed-identity
  references; Terraform must not read secret values into its state.
- Application uploads remain public for the existing avatar feature. Terraform
  **state must never use that public uploads container**.
- Terraform state and saved plans can contain sensitive infrastructure data even
  when inputs are marked sensitive. Do not commit them, print them in Actions
  logs, or publish them as unrestricted artifacts.

### Authentication and permissions

Use Azure OIDC federation for the GitHub `production` environment, with a subject
restricted to this repository and environment. Keep these identifiers in that
environment's GitHub secrets:

| Secret | Purpose |
|---|---|
| `AZURE_CLIENT_ID` | Federated deployment application's client ID |
| `AZURE_TENANT_ID` | Azure tenant |
| `AZURE_SUBSCRIPTION_ID` | Production subscription |

No `AZURE_CLIENT_SECRET` is needed. Restrict the GitHub environment to `main`;
leave required reviewers disabled for routine automatic releases. Protect `main`
with required CI checks. PR validation must not receive production credentials
or state access; run cloud-connected adoption plans only from trusted code.

Grant the deployment identity only the required scopes: ACR push access, resource
management in the production resource group, application blob data access for
Terraform's storage operations, and state-container data access. Managing role
assignments also requires appropriate RBAC administration rights; Contributor
alone does not grant those rights. Limit assignment privileges to the relevant
resources/roles where Azure supports it. Building the web image needs read access
to its Firebase configuration in Key Vault, not arbitrary application secrets.

Next.js public Firebase/API settings are compiled into the web image. Missing
build configuration must fail the release; changing only Container App runtime
environment variables does not update browser configuration.

### Release configuration

Configure `TERRAFORM_PRODUCTION_READY` as a **repository variable**, not an
environment-only variable: job scheduling must read it before entering the
`production` environment. Set the remaining variables on that environment:

| Variable | Value |
|---|---|
| `TFSTATE_RESOURCE_GROUP` | Dedicated state-backend resource group |
| `TFSTATE_STORAGE_ACCOUNT` | Dedicated state storage account |
| `TFSTATE_CONTAINER` | Private application-state container |
| `TF_PRODUCTION_CONFIG_JSON` | Nonsecret JSON object of reviewed production Terraform inputs |

The application backend key is `production.tfstate`. Build the configuration
object from `infra/terraform/production.tfvars.example` and live inventory;
include `subscription_id`, the ACR resource group, existing settings,
custom-domain certificate IDs, and secret references, never secret values.
Each application's settings include its revision mode, inactive-revision limit,
and traffic weights as well as sizing and scaling. Preserve a live plain
`FIREBASE_PROJECT_ID` through `additional_environment_variables.api` if that is
how it is currently configured; do not change the Firebase project during adoption.
The workflow supplies `api_image` and `web_image` from
validated release artifacts; it removes those fields from inventory so stale
configuration cannot override the new image digests.

The automatic path refuses empty/unadopted state and any planned creation,
deletion, replacement, or import. Future infrastructure additions must first go
through a separately reviewed operator plan/apply while releases are paused.
Do not bypass the guard or flip readiness back to resume legacy writers.
It also requires both applications to route **100% of traffic to the latest
revision**. A pinned historical revision or traffic split would otherwise let
image deployment and smoke checks succeed while users still receive old code.
The adoption configuration can preserve existing routing, but any transition
to latest-revision routing requires a separate reviewed operator change before
enabling automatic releases. Do not silently change traffic during import.

Use **Deploy Production** (`deploy-production.yml`) on `main`, or the local
wrapper (GitHub CLI authentication required):

```bash
./scripts/deploy-prod.sh
```

That wrapper dispatches the same workflow; it does not build locally or write to
Azure directly. Before readiness is enabled, it reports that deployment is
disabled. API and web image digests are retained as release artifacts; record
them in the release record before those artifacts expire.

### One-time production adoption

An authorized operator must perform this procedure; normal CI must not attempt
to guess imports or create a replacement production stack.

1. **Freeze deployment writers.** Disable the legacy deployment workflows and
   wait for all queued/in-progress releases to finish. Pause local deployments
   and domain-editing scripts. Keep `TERRAFORM_PRODUCTION_READY=false`.
2. **Inventory production.** Record resource IDs, regions, tags, identities,
   existing role-assignment IDs, application revisions/image digests, environment
   variables, secret *references*, scaling, ingress, domains, certificates, and
   storage/logging settings. Do not export secret values. Back up important
   production data and record the current healthy image digests for rollback.
3. **Bootstrap state separately.** Review and apply `infra/bootstrap` using an
   authorized operator identity. Its initial local state is sensitive: keep it
   securely, migrate it to its operator-only remote state container after the
   backend exists, and retain recovery copies. The application deployment
   identity must not have write access to bootstrap state. The application state
   must not own its own backend.
   Verify private container access, versioning, soft deletion, and identity access
   before initializing the production root.
4. **Configure, initialize, and import.** Populate production inputs from the
   inventory, including currently deployed immutable images and all live custom
   domains/certificate bindings. Initialize the Azure backend using Entra ID.
   Import every resource Terraform will manage, including existing role
   assignments and the uploads container. Import adopts resources; it does not
   make the configuration match them.
5. **Review a full normal plan.** Reconcile the configuration with live settings
   until the post-import plan is a no-op. Do not use a refresh-only plan as proof
   of configuration parity. Do not use `-target`, disable safeguards, or apply
   proposed replacements merely to finish adoption. Certificate bindings and
   existing identities must survive unchanged. Any intentional infrastructure
   change needs its own reviewed plan.
   The old pipeline used image tags; Terraform requires digests. Verify each
   digest identifies the exact image currently running (not simply whatever a
   mutable tag points to today). If necessary, first review and apply an
   operator-only normalization plan changing **only** those two image references
   to equivalent digests. Reject unrelated changes and re-plan to a no-op
   afterward. This is not an automatic migration step.
   Verify that both apps route 100% of traffic to their latest revision. If the
   inventory instead shows pinned revisions or split traffic, resolve the rollout
   policy through a separate reviewed change and obtain a fresh no-op plan;
   automatic releases deliberately reject those configurations.
6. **Enable the new writer.** After recording approval of the no-op plan, configure
   the workflow inputs below, set `TERRAFORM_PRODUCTION_READY=true`, and dispatch
   the release workflow on `main`. Keep legacy workflows disabled throughout.
7. **Verify and retire.** Verify API/browser smoke checks on the production
   custom domains and confirm another plan is clean using the released digests.
   Only then remove the retained Bicep templates and legacy workflow files.
   Never resume Azure CLI image/configuration writes after Terraform takes
   ownership.

Do not run the historical custom-domain setup/removal scripts after cutover:
they bypass Terraform and can also touch beta resources. Inventory and preserve
any existing bindings in Terraform instead. Azure-managed certificate issuance
and renewal must be checked as part of the adoption review.

### Operator commands

Use Terraform **1.10.5** and the committed provider lockfiles. Examples below
assume the repository root is the working directory and an authorized Azure CLI
login. They are **manual migration steps**, not commands to run before reviewing
the inventory. Never commit the filled-in variable files.

```bash
cp infra/bootstrap/production.tfvars.example infra/bootstrap/production.tfvars
# Fill in the dedicated backend names, region, subscription and Entra object IDs.
terraform -chdir=infra/bootstrap init -lockfile=readonly
terraform -chdir=infra/bootstrap plan -var-file=production.tfvars -out=bootstrap.tfplan
# Review the plan before applying.
terraform -chdir=infra/bootstrap apply bootstrap.tfplan
```

After backend creation and RBAC propagation, use
`infra/bootstrap/backend.tf.example` to configure the bootstrap root's own
remote backend and run `init -migrate-state` with the settings from
`bootstrap_backend_config` (operator-only container, key `bootstrap.tfstate`).
Use `backend_config` only for the application state. These are separate private
containers; keep the operator and deployment principal sets disjoint and avoid
broader inherited data roles that would bypass that separation.
Verify the remote copy before
securely removing local state and backups. Do not run subsequent bootstrap
operations against a new empty local state.

For application adoption, configure the backend using the matching bootstrap
outputs, and supply current images through `TF_VAR_api_image` and
`TF_VAR_web_image`:

```bash
cp infra/terraform/production.tfvars.example infra/terraform/production.tfvars
# Fill in actual production inventory, not the example placeholders.
terraform -chdir=infra/terraform init -lockfile=readonly \
  -backend-config="resource_group_name=$TFSTATE_RESOURCE_GROUP" \
  -backend-config="storage_account_name=$TFSTATE_STORAGE_ACCOUNT" \
  -backend-config="container_name=$TFSTATE_CONTAINER" \
  -backend-config="key=production.tfstate"
```

Import each managed address using its verified Azure ID:

```bash
terraform -chdir=infra/terraform import -var-file=production.tfvars \
  'azurerm_container_app.apps["api"]' "$EXISTING_API_ARM_ID"
```

The `import_address_map` output definition lists the application, environment,
logging, storage, role-assignment, and custom-domain addresses and import ID
formats. Import all of them, not only the API example. Certificate *bindings*
are imported; the existing certificates themselves remain externally owned.
For Azure-managed certificates, the pinned AzureRM provider can read the binding
but cannot configure certificate issuance. A narrow binding-type ignore is
paired with a postcondition checking the inventoried certificate ID and
`SniEnabled`; mismatches block release rather than silently unbinding a domain.
If the live deployment uses features not represented by the configuration
(such as additional containers, volumes, or private networking),
extend and review the model before enabling cutover rather than removing them.

```bash
terraform -chdir=infra/terraform plan -var-file=production.tfvars \
  -detailed-exitcode -out=adoption.tfplan
# 0: no changes; 1: error; 2: changes requiring investigation/review.
```

Do not set readiness until the normal post-adoption plan is clean and its
review is recorded. Backend leases serialize state writes, but they do not stop
legacy Azure CLI deployments; the writer freeze is mandatory.

### Rollback and recovery

Record both released image digests for each successful deployment. Roll back an
application by dispatching the same production pipeline with known-good digest
references; do not overwrite image tags or use `az containerapp update`.
Both `api_image` and `web_image` inputs are required for rollback. To roll back
only one service, supply its previous digest and the other service's current
digest. These must reference `burnbuddyacr.azurecr.io/burnbuddy/api@sha256:…` and
`burnbuddyacr.azurecr.io/burnbuddy/web@sha256:…`, respectively. The rollback path
checks that the images still exist and runs quality checks, the Terraform plan
guard, and smoke tests; it does not rebuild the historical images.
An application rollback does not reverse infrastructure changes or database
writes. Review an infrastructure revert with a fresh Terraform plan.

If apply or smoke checks fail, inspect the failed release before starting another
deployment. Terraform apply is not transactional: refresh and plan against the
actual resulting state rather than assuming nothing changed. Restore remote
state versions only for state recovery after investigating the live resources;
restoring state alone does not roll back Azure. Never force-unlock state until
the previous writer is confirmed stopped.
