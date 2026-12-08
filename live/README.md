# live

Terragrunt configuration: one directory per AWS account, one per environment.
The plan is in [docs/MIGRATION_TERRAGRUNT_OPENTOFU.md](../docs/MIGRATION_TERRAGRUNT_OPENTOFU.md).

```text
root.hcl                      backend, state encryption, providers (included by every unit)
staging-account/
  account.hcl                 account ID and account-wide settings
  account/terragrunt.hcl      account unit (modules/account)
production-account/
  account.hcl
  account/terragrunt.hcl
```

Tools: the versions in [`.tool-versions`](../.tool-versions) (`mise install`).

## Safety checks

- The installation's identity comes from environment variables, not files:
  `AWS_REGION`, `PROJECT_NAME`, `GITHUB_REPOSITORY`, and per
  `live/<prefix>-account` directory `<PREFIX>_ACCOUNT_ID` and
  `<PREFIX>_ALERT_EMAILS` (for example `STAGING_ACCOUNT_ID`). In CI they are
  GitHub repository variables; locally, load them from `.env`
  ([`.env.example`](../.env.example)). `root.hcl` stops with a message naming
  any that is missing or malformed.
- The generated AWS provider sets `allowed_account_ids` to that account ID.
  With another account's credentials every run fails before it reads or
  changes anything.

## Bootstrap an account

Once per account, by an administrator, from a workstation. The CI roles do
not exist yet. Run every command in `live/<account>/account`, signed in to
that account (for example `export AWS_PROFILE=...`).

1. Load the variables of [`.env.example`](../.env.example) (`set -a; . ./.env;
   set +a` from the repository root), set the same names as GitHub repository
   variables for CI, and check `budget_limit_amount` in
   `live/<account>/account.hcl`.
2. Create the state bucket, the state key and the CI roles, with the state in
   a local file (`bootstrap.tfstate` in this directory, ignored by git):

   ```bash
   ACCOUNT_BOOTSTRAP=true terragrunt run -- apply
   ```

3. Move the state into the new bucket. Without `ACCOUNT_BOOTSTRAP`, the
   generated backend is S3. Answer `yes` to copy the state:

   ```bash
   terragrunt run -- init -migrate-state
   ```

4. Check that the bucket now holds the state. The plan must show no changes:

   ```bash
   terragrunt run -- plan
   ```

5. Delete the local copies:

   ```bash
   rm bootstrap.tfstate bootstrap.tfstate.backup
   ```

6. Confirm the subscription email that SNS sends to each alert address.

From then on CI plans and applies this unit like any other. The account unit's
state is encrypted at rest with the state key (SSE-KMS), but not with OpenTofu
state encryption: the unit manages the key itself. It holds no secrets.

The state key and bucket have `prevent_destroy`, and the key policy denies
disabling or deleting the key to everyone outside `state_key_admin_arns`.

## GitHub environments

The CI roles trust GitHub Actions jobs by environment name. Create these
environments in the repository settings before CI runs:

| Environment | Account | Deployment branches | Reviewers | Role |
| --- | --- | --- | --- | --- |
| `developer-plan`, `staging-plan` | staging | any | none | `<name>-ci-plan` |
| `developer`, `staging` | staging | `module` only | none | `<name>-ci-apply` |
| `production-plan` | production | `module` only | none | `<name>-ci-plan` |
| `production` | production | `module` only | required | `<name>-ci-apply` |

The branch rules matter: anyone who can push a branch can write a workflow
that names an environment. Only the branch rule keeps such a workflow out of
`production-plan` and the apply environments.

Role ARNs follow from the variables: `arn:aws:iam::<PREFIX>_ACCOUNT_ID:role/<PROJECT_NAME>-ci-plan`
and `arn:aws:iam::<PREFIX>_ACCOUNT_ID:role/<PROJECT_NAME>-ci-apply`. The `account` unit also
outputs them.

## CI

`.github/workflows/`, with the scripts in `scripts/ci/` (see the plan, phase 3):

- `pull-request.yml`: checks, then plans of `developer` (with the staging
  account unit) and `staging` with the plan role. The result line of each unit
  goes to a pull request comment.
- `deploy.yml`: on merge to `module`, applies the staging account, `developer`
  and `staging` with smoke tests in between, then plans the production
  account and `production` and applies them after a reviewer approves.
- `drift.yml`: weekly `plan -detailed-exitcode` of everything; drift fails the
  job.

Run the same checks locally with `scripts/ci/check.sh` (tools from
`.tool-versions`).

