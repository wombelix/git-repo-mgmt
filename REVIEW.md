<!--
SPDX-FileCopyrightText: 2026 Dominik Wombacher <dominik@wombacher.cc>

SPDX-License-Identifier: Apache-2.0
-->

# Security review notes

Date: 2026-12-16. Status: input for a later full review of this repo.

## Table of Contents

* [Scope](#scope)
* [How to use this document](#how-to-use-this-document)
* [Finding index](#finding-index)
* [Findings](#findings)
* [Findings in other reviews that name this repo](#findings-in-other-reviews-that-name-this-repo)
* [Open checks](#open-checks)
* [How the facts were verified](#how-the-facts-were-verified)

## Scope

This repo did not get a full review. These notes come from the review of
`infra-automation` at commit `32bd74b`. They hold what that review found
in this repo on the way.

| Repository | Commit | Read |
| --- | --- | --- |
| `git-repo-mgmt` (this repo) | `182990e` | `terraform.tf`, `git_deploy_key.tf`, `modules/repos/aws_iam.tf`, `locals.tf`, parts of `aws_ssh_key.tf` and `variables.tf`, both workflows |
| `build-helper-scripts` | `7ea23bf` | `.github/workflows/mirror.yml` |
| `infra-automation` | `32bd74b` | in full |

Not read: `modules/repos/git_forges.tf`, `modules/repos/aws_account.tf`,
`providers.tf`, the `repo_*.tf` files beyond their feature flags, and
`git-mirror.sh` in `build-helper-scripts`.

No AWS access and no access to the forges was available.

## How to use this document

* A full review of this repo should start from these notes and from the
  findings listed in
  [Findings in other reviews that name this repo](#findings-in-other-reviews-that-name-this-repo).
* "Automation H1" means finding H1 in `infra-automation/REVIEW.md`. "Org
  H4" means finding H4 in `infra-aws-org/REVIEW.md`.
* Code snippets are drafts. None of them was applied or tested.
* Statements marked "Not verified" could not be confirmed from docs or
  code. Confirm them before acting on them.

## Finding index

| ID | Severity | Title |
| --- | --- | --- |
| N1 | Medium | One shared deploy key for the mirrors of all repos |
| N2 | Medium | Path limits in the repo role policies have no effect today |
| N3 | Medium | Lock table access is not limited per repo |
| N4 | Low | `kms:Decrypt` of the deploy key feature has no condition |
| N5 | Low | Repo role trust does not bind the workflow |

## Findings

### N1 One shared deploy key for the mirrors of all repos

Where:

* `git_deploy_key.tf:5-20`, module `git-deploy-key`
* `modules/repos/aws_iam.tf:171-224`, policy `SSMGitDeployKeyReadAccess`
* `build-helper-scripts/.github/workflows/mirror.yml`, steps "Fetch SSH
  deploy key from SSM" and "Mirror to platforms"

Problem: one SSH key pair under `/projects/_git-deploy-key/` is used to
push to the mirrors on GitLab, Codeberg and SourceHut. 16 repos set
`enable_aws_ssm_read_git_deploy_key`. Each of their
`GitHubOIDC-<repo>-ResourceAccess` roles can read the private key. Each
role trusts every workflow on `main` of its repo. So a push to `main` of
one repo, or code in any action that runs there, can read a key that
pushes to the mirrors of all repos.

Effect: changed mirrors. AWS is not affected, because Git sync and the
OpenTofu workflow read from GitHub. People and tools that clone from a
mirror are affected.

The comment in `git_deploy_key.tf:7` calls the shared key an interim
solution, to be replaced by a key per repo.

Not verified:

* How the public key is registered on the three forges: on the user
  account, or as deploy key per repo. A search for `deploy_key` in
  `modules/repos/git_forges.tf` finds nothing, so this code does not
  register it.
* What this key can do on each forge besides pushing to the mirrors.
* If the mirror push needs force push.

Options, from cheap to complete:

1. Bind the repo roles to the mirror workflow, see N5. A workflow of the
   repo itself can then no longer read this key. Only code on `main` of
   `build-helper-scripts` can. This needs a second role for repos that use
   their role for other workflows too, for example `domain-mgmt`.
2. Pin all refs in the mirror workflow to commit SHAs, see org M7. The
   refs today are `wombelix/params2env@main`, `actions/checkout@v7`,
   `aws-actions/configure-aws-credentials@v6` and a checkout of the default
   branch of `build-helper-scripts`.
3. One key per repo. The module creates a key pair per repo already with
   `enable_aws_ssh_key`, under `/projects/<repo>/`. Register its public key
   as deploy key with write access on each mirror of that repo, and change
   the default of `mirror_key_ssm_path` in the mirror workflow. A leaked
   key then reaches the mirrors of one repo. Not verified: that all three
   forges offer deploy keys per repo with write access, and that the
   providers in use can manage them.
4. Protect `main` on the mirrors against force push where the forge offers
   it. A leaked key can then add commits and cannot rewrite history. This
   depends on the third open point above.

Rotation: `aws_ssh_key_version` replaces a key pair. Rotate the shared
key after option 1 or 3 is in place, because it has been readable by all
16 repos so far.

### N2 Path limits in the repo role policies have no effect today

Where: `modules/repos/aws_iam.tf:70-88`, statements `S3ListBucket` and
`S3StateAccess`.

Problem: the inline policy limits each repo role to
`opentofu-states/<repo>/*`. The bucket policy in `infra-automation` allows
every role named `GitHubOIDC-*-ResourceAccess` on all of
`opentofu-states/*`. Inside one account that allow is enough, so the limit
here does nothing. See automation H1 for the full description.

The fix is in `infra-automation`. Work in this repo after that fix:

1. Run `tofu plan` in `domain-mgmt`, the only repo with
   `enable_aws_opentofu_backend`. Its `s3:ListBucket` is then limited by
   the condition `s3:prefix` with the value
   `opentofu-states/domain-mgmt/*`. Not verified: that the S3 backend sends
   a prefix that matches this pattern for every list call. Widen the
   pattern if the plan fails with access denied on `ListBucket`.
2. This repo itself uses `GitRepoMgmtRole` and is not affected.

### N3 Lock table access is not limited per repo

Where: `modules/repos/aws_iam.tf:90-100`, statement `DynamoDBLocking`.

Problem: every repo role with the backend feature gets read, write and
delete on all items of the lock table. A role can remove the lock of
another repo or change its digest item. That blocks runs of the other
repo. Today the table policy in `infra-automation` grants the same to all
repo roles, see automation H1.

Fix plan, after automation H1:

```hcl
condition {
  test     = "ForAllValues:StringLike"
  variable = "dynamodb:LeadingKeys"
  values   = ["${var.aws_s3_bucket}/${var.aws_s3_bucket_state_prefix}/${var.repo_name}/*"]
}
```

`dynamodb:LeadingKeys` is listed for `GetItem`, `PutItem` and `DeleteItem`.
`dynamodb:DescribeTable` has no item and needs its own statement without
the condition. Not verified: the exact `LockID` values that the S3 backend
writes. Read some items of the table first, see open check C2.

### N4 kms:Decrypt of the deploy key feature has no condition

Where: `modules/repos/aws_iam.tf:198-216`, statements
`KMSDecryptGitDeployKeyPrimary` and `KMSDecryptGitDeployKeyReplica`.

Problem: the feature needs `kms:Decrypt` for one SecureString parameter.
The statements allow it on the backend key without a condition. That key
also encrypts all state objects and the client-side encrypted state. The
grant is what lets a mirror-only role read state in automation H1.

Parameter Store sends the encryption context `PARAMETER_ARN` with the ARN
of the parameter. Source:
<https://docs.aws.amazon.com/systems-manager/latest/userguide/secure-string-parameter-kms-encryption.html>

Fix plan:

```hcl
condition {
  test     = "StringLike"
  variable = "kms:EncryptionContext:PARAMETER_ARN"
  values   = [local.ssm_git_deploy_key_path_primary]
}
```

Use the replica path in the replica statement. `kms:DescribeKey` has no
encryption context and needs its own statement. The same condition fits
the KMS use of `enable_aws_ssm_read`, if that feature gets a KMS statement
later. Today it has none.

### N5 Repo role trust does not bind the workflow

Where: `modules/repos/aws_iam.tf:7-31` and
`modules/repos/locals.tf:296-303`.

Problem: the trust policy compares `sub` only. Every workflow file on
`main` of the repo can assume the role. `locals.tf` already adds the `sub`
format with immutable IDs, which covers the rename risk for new repos.

IAM offers `job_workflow_ref` as condition key for
`token.actions.githubusercontent.com`. Source:
<https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_iam-condition-keys.html>

Fix plan for roles that serve the mirror workflow only:

```hcl
condition {
  test     = "StringEquals"
  variable = "token.actions.githubusercontent.com:job_workflow_ref"
  values   = ["wombelix/build-helper-scripts/.github/workflows/mirror.yml@refs/heads/main"]
}
```

1. Not verified: the exact claim value for a job that calls a reusable
   workflow. Read it from a real token first, see open check C1.
2. If the mirror workflow is pinned to a commit SHA in the callers, the
   claim value changes with each pin. Check its format in the same test.
3. Roles with other features need a list of allowed workflow files as
   module input, or a second role for mirroring.
4. Automation M2 plans the same condition for `GitRepoMgmtRole`.

## Findings in other reviews that name this repo

| Finding | Topic |
| --- | --- |
| Org H1, GitHub side | Ruleset and signed commits for `main` |
| Org H2 | State backend trusts role names from any org account |
| Org H4 | A push to this repo controls vending, roles and tokens. Movable refs in `opentofu.yml`. |
| Org M7 | Mirror workflow uses a movable ref with an OIDC token |
| Org L7 | Checks do not run in CI |
| Org L8 | Role name length, `<repo>-ProjectRole` |
| Org L13 | Parking process for accounts |
| Org L16 | Account and org IDs are public |
| Automation H1 | Every repo role can read and overwrite the state of all repos |
| Automation M1 | `GitRepoMgmtRole` can create roles without the boundary |
| Automation M2 | OIDC trust of `GitRepoMgmtRole` |

Notes for the full review:

* Automation M1 adds the condition `iam:PermissionsBoundary` to
  `iam:CreateRole`. This repo passes the boundary in
  `modules/repos/aws_iam.tf:59`, so no change is needed here.
* The forge tokens under `/secrets/` are long-lived. Their scopes on
  GitHub, GitLab, Codeberg and SourceHut were not checked.
* `.params2env.yaml` and the step "Load secrets from SSM" write the tokens
  to the job environment. Every later step of the job can read them.

## Open checks

None of these commands was run.

C1, claim values for N5. Add a temporary step to a test workflow that
prints the claims of the OIDC token without the signature. Run it once in
a normal job and once through the reusable mirror workflow. Remove it
afterwards. Never print the full token.

```bash
curl -sS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" \
  | jq -r '.value | split(".")[1] | gsub("-";"+") | gsub("_";"/")
      | . + ("=" * ((4 - length % 4) % 4)) | @base64d | fromjson
      | {sub, repository_id, repository_owner_id, job_workflow_ref}'
```

C2, lock items for N3. Run in the automation account.

```bash
aws dynamodb scan --table-name dominik-wombacher-iac-opentofu \
  --projection-expression LockID --region eu-central-1
```

C3, deploy key on the forges, for N1. Look in the settings of each forge
where the public key from
`/projects/_git-deploy-key/ssh-public-key-openssh` is registered: user
account or single repos, read or write.

C4, test of automation H1 from this side: see open check C3 in
`infra-automation/REVIEW.md`.

## How the facts were verified

* The repo counts come from a `grep` for the feature flags in
  `repo_*.tf`: 16 repos with `enable_aws_iam_role = true`, 16 with
  `enable_aws_ssm_read_git_deploy_key = true`, 1 with
  `enable_aws_opentofu_backend = true`.
* Condition keys come from the public AWS service reference:

  ```bash
  curl -sS https://servicereference.us-east-1.amazonaws.com/v1/sts/sts.json \
    | jq '.Actions[] | select(.Name=="AssumeRoleWithWebIdentity")
        | .ActionConditionKeys'
  ```

* AWS documentation, through the links in each finding.
