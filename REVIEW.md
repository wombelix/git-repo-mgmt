<!--
SPDX-FileCopyrightText: 2026 Dominik Wombacher <dominik@wombacher.cc>

SPDX-License-Identifier: Apache-2.0
-->

# Security and best practice review

Review date: 2026-12-18. Focus: security, hardening and OpenTofu best
practices. It replaces the review notes from 2026-12-16 and holds all of
their content.

## Table of Contents

* [Scope](#scope)
* [How to use this document](#how-to-use-this-document)
* [Background](#background)
* [Decisions taken during the review](#decisions-taken-during-the-review)
* [Open decisions](#open-decisions)
* [Finding index](#finding-index)
* [High findings](#high-findings)
* [Medium findings](#medium-findings)
* [Low findings](#low-findings)
* [Findings in other reviews that name this repo](#findings-in-other-reviews-that-name-this-repo)
* [Checked without finding](#checked-without-finding)
* [Open checks](#open-checks)
* [Suggested order of work](#suggested-order-of-work)
* [How the facts were verified](#how-the-facts-were-verified)
* [Check commands](#check-commands)

## Scope

Line numbers refer to these commits.

| Repository | Commit | Read |
| --- | --- | --- |
| `git-repo-mgmt` (this repo) | `e4a9d9b` | in full |
| `infra-automation` | `4f99e20` | `REVIEW.md`, `cfn/iac.yaml:340-668` |
| `infra-aws-org` | `522dd6b` | `REVIEW.md`, `cfn/iac.yaml:140-345`, `cfn/scp.yaml:205-272` |
| `build-helper-scripts` | `7ea23bf` | `.github/workflows/mirror.yml`, `git-mirror.sh`, part of `_global.sh` |
| `params2env` | `f322169` | parts of `REVIEW.md` and `README.md` |

`infra-automation/REVIEW.md` is the automation review. Its findings are
named "automation H1" and so on. `infra-aws-org/REVIEW.md` is the org
review, with "org H1" and so on. Findings of both that need work in this
repo are repeated here with all facts, so this document can be used alone.

No AWS access and no access to the forges was available. All statements
about deployed state come from the code. Everything that needs a look at
AWS or at a forge is listed in [Open checks](#open-checks).

## How to use this document

* Each finding has an ID, the affected files with line numbers, the
  problem, a fix plan and a source.
* Fix one finding per change. Follow [Check commands](#check-commands).
* Code snippets are drafts. None of them was applied or tested.
* Line numbers drift. If a line does not match, search for the resource
  name or the `sid` that the finding mentions.
* Statements marked "Not verified" could not be confirmed from docs or
  code. Confirm them before acting on them.
* Severity: High means a path to full control of the repos, the roles or
  the accounts, or a missing base control. Medium means a control that
  does not do what its name says, or a clear gap. Low means cleanup,
  consistency and small hardening.

## Background

### Identifiers

| Item | Value |
| --- | --- |
| Automation account | `992382418145`, in OU `Shared` |
| Management account | `992382651568` |
| Organization ID | `o-37w8eaobo2` |
| OU `Projects` | `ou-lp71-146074dn` |
| OU `Suspended` | `ou-lp71-1e888z5z` |
| State bucket | `dominik-wombacher-iac-opentofu`, `eu-central-1` |
| Lock table | `dominik-wombacher-iac-opentofu` |
| KMS key | `mrk-9888e66a1d1d4d4c8c92b2a3d3cd2b85`, alias `backend-encryption` |
| Replica region | `eu-west-1` |
| GitHub user | `wombelix`, user ID `16312366` |

### How the parts work together

1. Each `repo_*.tf` file calls the module `modules/repos` once. The module
   creates the repo on GitHub, GitLab, Codeberg and SourceHut. GitHub is
   the primary forge, the other three are mirrors.
2. `.github/workflows/opentofu.yml` runs on every push to `main` that
   changes OpenTofu files. It assumes `GitRepoMgmtRole` in the automation
   account through GitHub OIDC, loads four forge tokens from Parameter
   Store into the job environment and runs `tofu plan` and `tofu apply`.
   There is no approval step.
3. With `enable_aws_iam_role` the module creates the role
   `GitHubOIDC-<repo>-ResourceAccess` in the automation account, with the
   boundary `GitRepoMgmtPermissionBoundary` and one inline policy per
   feature flag. 16 repos have such a role.
4. With `enable_aws_ssh_key` the module creates an SSH key pair and stores
   it under `/projects/<repo>/` in Parameter Store, in both regions.
   `git_deploy_key.tf` uses this for one shared key pair under
   `/projects/_git-deploy-key/`.
5. The mirror workflow of `build-helper-scripts` runs in each repo on a
   push to `main`. It assumes the `ResourceAccess` role of the calling
   repo, reads the shared private key and pushes the branch and all tags
   to the three mirrors.
6. With `enable_aws_account` the module assumes `AccountVendingRole` in
   the management account, creates an AWS account in the `Projects` OU and
   a stack instance of the `ProjectRole` StackSet. The StackSet creates
   `<repo>-ProjectRole` with `AdministratorAccess`. Only the
   `ResourceAccess` role of that repo can assume it. No repo uses this
   feature yet.
7. State is stored in the bucket of the automation account, with a
   DynamoDB lock table. One KMS key encrypts the state objects, the
   client-side encrypted state and the SecureString parameters.

### Trust chain

A push to `main` of this repo reaches, without any other step:

* the tokens for GitHub, GitLab, Codeberg and SourceHut
* all 16 `ResourceAccess` roles, their policies and their trust
* account vending, and with it admin access to every project account

If the GitHub token can write to other repos, it also reaches
`infra-aws-org` and `infra-automation`. CloudFormation Git sync deploys
every push to `main` of these two repos. See H1.

### Facts about the platform that the findings rely on

* Inside one account, an allow in a bucket policy or table policy is
  enough for a call. The identity policy does not need the same allow.
  KMS keys and role trust policies are exceptions. Source:
  <https://aws.amazon.com/blogs/security/announcing-an-update-to-iam-role-trust-policy-behavior/>
* A provider configuration is needed for every operation on a resource,
  also for its destroy. A module that is called by another module must
  not contain `provider` blocks. Source:
  <https://opentofu.org/docs/language/modules/develop/providers/>
* A closed AWS account can be reopened for 90 days. After that it is
  deleted for good. Closing is limited by a quota per 30 days. Sources:
  <https://repost.aws/knowledge-center/organizations-suspended-console>
  and
  <https://aws.amazon.com/blogs/mt/aws-organizations-now-provides-a-simple-scalable-and-more-secure-way-to-close-your-member-accounts/>
* IAM role names and role session names are limited to 64 characters.
  Source:
  <https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_iam-quotas.html>.
  Not verified in this review, the org review states the same in L8.

## Decisions taken during the review

Agreed with the repository owner on 2026-12-18.

| Topic | Decision |
| --- | --- |
| Deploy keys | Long-term goal: one SSH deploy key per repo, registered per repo on each mirror. See H2. |
| SourceHut deploy keys | The owner maintains the `wombelix/sourcehut` provider. Deploy key support there is a cross-repo task, to plan when H2 is worked on. |
| SourceHut future | The repos are planned to move away from SourceHut within about six months, so by mid 2027. |
| Archive on destroy | Make it the default where the provider supports it: GitHub, GitLab, Codeberg. See M4. |
| Archived repos on SourceHut | SourceHut has no archive function. The `[ARCHIVED]` prefix in the description stays as marker. |
| Finding IDs | The IDs N1 to N5 of the earlier notes are replaced, see [Finding index](#finding-index). |

## Open decisions

No decision was taken on these. Each row has a recommendation.

| Topic | Recommendation |
| --- | --- |
| H1, approval for apply | GitHub environment with a required reviewer for the apply job. |
| H2, SourceHut | Decide the order first: if the SourceHut mirrors are removed before H2 is done, the provider work is not needed. |
| H3, signed commits | Follow org H1: ruleset with signed commits for all repos that are not archived. |
| M3, mirror role | A second role per repo for mirroring only, bound to the mirror workflow. |
| M4, account closing | A plan check in the workflow that stops on a delete of an account or a repo. |
| L8 and L9, tools | One update tool for actions and providers. Renovate or Dependabot. |

## Finding index

| ID | Severity | Title | Earlier ID |
| --- | --- | --- | --- |
| H1 | High | A push to `main` applies unattended with all tokens and roles | org H4 |
| H2 | High | One shared deploy key on account level for all mirrors | N1 |
| H3 | High | No branch rules and no security settings for the GitHub repos | org H1, GitHub side |
| M1 | Medium | Path limits in the repo role policies have no effect today | N2 |
| M2 | Medium | Lock table access is not limited per repo | N3 |
| M3 | Medium | Repo role trust does not bind the workflow | N5 |
| M4 | Medium | Removing a repo deletes it on all forges and closes its account | new |
| M5 | Medium | The module holds provider configurations | new |
| M6 | Medium | Movable refs in both workflows | org H4, org M7 |
| L1 | Low | `kms:Decrypt` of the deploy key feature has no condition | N4 |
| L2 | Low | State encryption is not enforced and the plan is not encrypted | new |
| L3 | Low | AWS providers do not check the account ID | new |
| L4 | Low | SSH key handling | new |
| L5 | Low | `repo_name` is not checked against the name limits | org L8 |
| L6 | Low | Cross-account assume allows every account ID | new |
| L7 | Low | Workflow hardening | new |
| L8 | Low | Checks are thin and do not run in CI | org L7 |
| L9 | Low | Providers are 11 months behind | new |
| L10 | Low | No branch protection on the mirrors | new |
| L11 | Low | Cleanup | new |

## High findings

### H1 A push to main applies unattended with all tokens and roles

Where:

* `.github/workflows/opentofu.yml:7-17`, trigger
* `.github/workflows/opentofu.yml:54-61`, steps "Load secrets from SSM",
  "OpenTofu Plan" and "OpenTofu Apply"
* `.params2env.yaml:10-15`, the four forge tokens
* `infra-automation/cfn/iac.yaml:417-438`, trust of `GitRepoMgmtRole`
* `infra-automation/cfn/iac.yaml:585-600`, access to the tokens

Problem: this is org H4, seen from this repo. `GitRepoMgmtRole` trusts
`repo:wombelix/git-repo-mgmt:ref:refs/heads/main`. The workflow runs
`tofu apply` on every push, in the same job as the plan, without approval.
A push to `main` therefore controls everything in
[Trust chain](#trust-chain).

New facts from this review:

* The tokens are long-lived and are written to the job environment. Every
  step after "Load secrets from SSM" can read them. Today these are the
  plan and the apply step only.
* The scope of the tokens is not known, see open check C4. If the GitHub
  token can push to `infra-aws-org` or `infra-automation`, a push here
  becomes full control of the management account and of the automation
  account, through Git sync.
* The same token is used to delete repos and, after H3, to manage the
  branch rules of all repos. Rules that are set with this token can also
  be removed with it.
* Through `AccountVendingRole` the job can set any `RepoName` on a stack
  instance. That moves the trust of a `ProjectRole` to another repo role.
* The mirror job of this repo runs with the same `sub`. Code on `main` of
  `build-helper-scripts` can assume `GitRepoMgmtRole`. See M3 and M6.

Fix plan:

1. H3 for this repo first. It is the main control.
2. M6, pin every ref in both workflows.
3. Automation M2, bind `GitRepoMgmtRole` to
   `opentofu.yml` with `job_workflow_ref`. The change is in
   `infra-automation`.
4. Run open check C4. Reduce each token to what the providers need.
   Set an expiry date where the forge offers one. For GitHub, use a
   fine-grained token that is limited to the repos managed here. Not
   verified: the exact permissions that provider 6.9.0 needs for
   `github_repository`, `github_actions_variable` and
   `github_repository_ruleset`.
5. To consider: a GitHub environment with a required reviewer for the
   apply job. Split plan and apply into two jobs for that. With one
   maintainer this is a manual confirm step after a look at the plan.
   The trust policy of `GitRepoMgmtRole` then needs the `sub` format of
   an environment. Not verified: that format, read it with open check C1.

What stays after this fix: a reviewed push still controls everything
above. That is the purpose of the repo.

### H2 One shared deploy key on account level for all mirrors

Where:

* `git_deploy_key.tf:5-20`, module `git-deploy-key`
* `modules/repos/aws_iam.tf:171-224`, policy `SSMGitDeployKeyReadAccess`
* `README.md:224-247`
* `build-helper-scripts/.github/workflows/mirror.yml:59-105`
* `build-helper-scripts/git-mirror.sh:47-79`

Problem: one SSH key pair under `/projects/_git-deploy-key/` is used to
push to the mirrors on GitLab, Codeberg and SourceHut. 16 repos set
`enable_aws_ssm_read_git_deploy_key`. Each of their `ResourceAccess`
roles can read the private key. Each role trusts every workflow on `main`
of its repo. So a push to `main` of one repo, or code in any action that
runs there, can read a key that pushes to the mirrors of all repos.

`README.md:246-247` says that the public key is added by hand on account
level on all target platforms. A key on account level acts as the user.
It can then push to every repo of the account on the three forges, also
to repos that are not managed here. Open check C3 confirms the real
state.

Effect: changed mirrors. AWS is not affected, because Git sync and the
OpenTofu workflow read from GitHub. People and tools that clone from a
mirror are affected.

The mirror workflow also keeps the private key in the job environment for
all later steps (`mirror.yml:68-79`). The `params2env` review lists this
as X6.

`git-mirror.sh:66-71` pushes the branch and the tags without force. So
force push can be blocked on the mirrors without breaking the workflow.

Not verified: what this key can do on each forge besides Git access.

Target state, decided: one key pair per repo, registered as deploy key
with write access on each mirror of that repo. A leaked key then reaches
the mirrors of one repo.

What exists for it at the pinned provider versions:

| Forge | Resource | Write access |
| --- | --- | --- |
| GitLab | `gitlab_deploy_key` | `can_push = true` |
| Codeberg | `gitea_repository_key` | `read_only = false` |
| SourceHut | none in the module today | GraphQL mutation `createDeployKey` with `mode` |

SourceHut: the git.sr.ht GraphQL API has `createDeployKey(repo, mode,
key)` and `deleteDeployKey`, with the scope `ACLS` read and write.
Source: <https://docs.sourcehut.org/git.sr.ht/>. The provider
`wombelix/sourcehut` needs a new resource for it. That is a cross-repo
task in `terraform-provider-sourcehut`. Not verified: the resource list
of provider 1.0.1 and the values of `mode`.

Fix plan for the target state:

1. Decide the SourceHut order, see [Open decisions](#open-decisions). If
   the SourceHut mirrors are removed first, set `mirror_sourcehut` to
   `false` in the callers and skip step 2. The `params2env` review plans
   that removal as X3.
2. Add a deploy key resource to the SourceHut provider, release it and
   raise the pin here.
3. Set `enable_aws_ssh_key` for every mirrored repo. The module then
   creates a key pair under `/projects/<repo>/`.
4. Register the public key per mirror. This key pair comes from an
   ephemeral resource and is written with write-only attributes, so the
   module cannot pass the public key to another resource directly. Read
   it back from Parameter Store. A public key in the state is no secret.

   ```hcl
   data "aws_ssm_parameter" "ssh_public_key" {
     count = var.enable_aws_ssh_key ? 1 : 0
     name  = local.ssh_public_key_openssh_path

     depends_on = [aws_ssm_parameter.ssh_public_key_openssh]
   }

   resource "gitlab_deploy_key" "mirror" {
     count    = var.enable_aws_ssh_key && var.enable_gitlab ? 1 : 0
     project  = gitlab_project.gitlab[0].id
     title    = "mirror"
     key      = data.aws_ssm_parameter.ssh_public_key[0].value
     can_push = true
   }
   ```

   Not verified: that the data source reads the new value in the same
   apply after a bump of `aws_ssh_key_version`. Test a rotation.
5. Give the repo roles read access to their own path. That is
   `enable_aws_ssm_read`, plus the KMS statement of L1.
6. Change the default of `mirror_key_ssm_path` in the mirror workflow to
   `/projects/<repo>/ssh-private-key-openssh`.
7. When all repos are moved: remove `enable_aws_ssm_read_git_deploy_key`
   from all repos, remove the policy `SSMGitDeployKeyReadAccess`, the
   variable, the two locals and the module `git-deploy-key`. Remove the
   shared public key from the three forge accounts.
8. Archived repos need no key. Nothing is pushed to them.

Steps that lower the risk before the target state is reached:

1. M3, bind the repo roles to the mirror workflow. A workflow of the repo
   itself can then no longer read the shared key.
2. M6, pin all refs in the mirror workflow.
3. L10, block force push on the mirrors. A leaked key can then add
   commits and cannot rewrite history.
4. Rotate the shared key after step 1, because it has been readable by 16
   repos so far. `aws_ssh_key_version` replaces a key pair. The new
   public key has to be added by hand on the three forges, and the old
   one removed.

### H3 No branch rules and no security settings for the GitHub repos

Where: `modules/repos/git_forges.tf:57-79`, resource `github_repository`.

Problem: this repo is the place where all GitHub repos are defined. It
sets name, description, visibility and four feature switches. It sets no
branch rules, no Actions settings and no security features. Org H1 names
a ruleset for `main` with signed commits as the main control for
`infra-aws-org`, `infra-automation` and this repo, and lists it as manual
work in the GitHub settings. Managed here, the same rules apply to every
repo and cannot be forgotten for a new one.

Missing today:

* Protection of `main` against deletion and force push.
* Required signed commits.
* Limits for GitHub Actions: which actions may run, and the default
  permissions of `GITHUB_TOKEN`.
* Security features: vulnerability alerts, secret scanning and push
  protection.

All 16 repo roles trust `ref:refs/heads/main`. So for these repos the
protection of `main` is also the protection of their AWS role.

Fix plan:

1. Ruleset per repo. All three rules exist in provider 6.9.0.

   ```hcl
   resource "github_repository_ruleset" "main" {
     count = var.enable_github && !var.archived ? 1 : 0

     name        = "main"
     repository  = github_repository.github[0].name
     target      = "branch"
     enforcement = "active"

     conditions {
       ref_name {
         include = ["~DEFAULT_BRANCH"]
         exclude = []
       }
     }

     rules {
       deletion            = true
       non_fast_forward    = true
       required_signatures = true
     }
   }
   ```

   Not verified: that rulesets are available for these repos on the
   current GitHub plan (same open point as in org H1), and how the
   resource behaves for an archived repo.
2. Set up commit signing before the rule is active, or every push is
   rejected. Org H1 holds the steps for the OpenPGP key on the YubiKey.
   Start with `required_signatures` in one test repo.
3. Default token permissions:

   ```hcl
   resource "github_workflow_repository_permissions" "github" {
     count = var.enable_github && !var.archived ? 1 : 0

     repository                       = github_repository.github[0].name
     default_workflow_permissions     = "read"
     can_approve_pull_request_reviews = false
   }
   ```

4. To consider: `github_actions_repository_permissions` with
   `allowed_actions = "selected"` and a pattern list. The list has to
   hold every action that any repo uses. Collect it first.
5. Add to `github_repository`: `vulnerability_alerts = true` and a
   `security_and_analysis` block with `secret_scanning` and
   `secret_scanning_push_protection`. Not verified: the block syntax and
   that both are free for public repos. Read the provider docs of the
   pinned version.
6. The GitHub token needs the permission to manage rulesets and Actions
   settings. See H1 step 4.
7. Run `tofu plan` and read it for all repos before the first apply.

Limit of this fix: the rules are set with the token of this repo. Whoever
controls a push here can remove them. They protect each repo against a
stolen session, a wrong force push and unsigned commits from another
path. They do not replace H1.

## Medium findings

### M1 Path limits in the repo role policies have no effect today

Where: `modules/repos/aws_iam.tf:70-88`, statements `S3ListBucket` and
`S3StateAccess`.

Problem: the inline policy limits each repo role to
`opentofu-states/<repo>/*`. The bucket policy in `infra-automation`
(`cfn/iac.yaml:168-196`) allows every role named
`GitHubOIDC-*-ResourceAccess` on all of `opentofu-states/*`. Inside one
account that allow is enough, so the limit here does nothing. The lock
table policy does the same. This is automation H1.

Effect: each of the 16 roles can list and download all state files. All
16 have `kms:Decrypt` on the backend key through the deploy key feature,
see L1. They can overwrite any state file and change lock items of other
repos.

The fix is in `infra-automation`: remove the role name pattern from the
bucket policy and from the table policy. Work in this repo after that
fix:

1. Run `tofu plan` in `domain-mgmt`, the only repo with
   `enable_aws_opentofu_backend`. Its `s3:ListBucket` is then limited by
   the condition `s3:prefix` with the value
   `opentofu-states/domain-mgmt/*`. Not verified: that the S3 backend
   sends a prefix that matches this pattern for every list call. Widen
   the pattern if the plan fails with access denied on `ListBucket`.
2. This repo itself uses `GitRepoMgmtRole` and is not affected.
3. Run open check C5. It must end with access denied.

What stays: the backend feature grants `kms:Decrypt`, `kms:Encrypt` and
`kms:GenerateDataKey` on the one shared key without condition
(`aws_iam.tf:102-126`). The client-side state encryption of OpenTofu has
no option for an encryption context, so a condition per repo is not
possible there. After the fix, the separation between repos rests on the
S3 path limit alone.

### M2 Lock table access is not limited per repo

Where: `modules/repos/aws_iam.tf:90-100`, statement `DynamoDBLocking`.

Problem: every repo role with the backend feature gets read, write and
delete on all items of the lock table. A role can remove the lock of
another repo or change its digest item. That blocks runs of the other
repo. Today the table policy in `infra-automation` grants the same to all
repo roles, see M1.

Fix plan, after automation H1:

```hcl
condition {
  test     = "ForAllValues:StringLike"
  variable = "dynamodb:LeadingKeys"
  values   = ["${var.aws_s3_bucket}/${var.aws_s3_bucket_state_prefix}/${var.repo_name}/*"]
}
```

`dynamodb:LeadingKeys` is listed for `GetItem`, `PutItem` and
`DeleteItem`. `dynamodb:DescribeTable` has no item and needs its own
statement without the condition. Not verified: the exact `LockID` values
that the S3 backend writes. Read some items of the table first, see open
check C2.

Alternative: OpenTofu has native S3 locking. A move to it removes the
table. Automation L3 notes what the role policies need for it.

### M3 Repo role trust does not bind the workflow

Where: `modules/repos/aws_iam.tf:7-31` and
`modules/repos/locals.tf:46-53`.

The earlier notes cited `locals.tf:296-303`. That reference was wrong.

Problem:

* The trust policy compares `aud` and `sub` only. Every workflow file on
  `main` of the repo can assume the role, also a reusable workflow from
  another repo that the repo calls.
* `locals.tf:49-53` trusts two `sub` formats: the old one with names and,
  according to the comment there, a new one with the immutable user ID
  and repo ID for repos created or renamed since 2026-07-15. Each repo
  uses one of them. The other one stays trusted without need. The name
  based format is the weaker one, because a freed name can be claimed by
  another account. Not verified: the new `sub` format. It was not
  checked against the GitHub docs.

IAM offers `job_workflow_ref`, `repository_id` and `repository_owner_id`
as condition keys for `token.actions.githubusercontent.com`. Source:
<https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_iam-condition-keys.html>

Fix plan:

1. Run open check C1. It shows the real `sub` and `job_workflow_ref` of
   a normal job and of the mirror job.
2. For roles that serve the mirror workflow only, add:

   ```hcl
   condition {
     test     = "StringEquals"
     variable = "token.actions.githubusercontent.com:job_workflow_ref"
     values   = ["wombelix/build-helper-scripts/.github/workflows/mirror.yml@refs/heads/main"]
   }
   ```

   Not verified: the exact claim value for a job that calls a reusable
   workflow. If the callers pin the mirror workflow to a commit SHA (M6),
   the claim value changes with each pin. Check its format in C1.
3. Five roles have other features too: `domain-mgmt`,
   `dominik-wombacher-cc`, `k8s-mgmt`, `wombacher-cc` and `wombacher-it`.
   They need a list of allowed workflow files as module input, or a
   second role for mirroring. The second role separates the two uses
   and is the recommendation.
4. Drop the `sub` format that a repo does not use. With the ID based
   format, `repository_id` and `repository_owner_id` add nothing. With
   the name based format, add both as conditions.
5. Automation M2 plans the same for `GitRepoMgmtRole`.

### M4 Removing a repo deletes it on all forges and closes its account

Where:

* `modules/repos/git_forges.tf:27`, `archive_on_destroy = false` for
  Codeberg
* `modules/repos/git_forges.tf:31-55` and `58-79`, no `archive_on_destroy`
  for GitLab and GitHub
* `modules/repos/aws_account.tf:14-29`, `close_on_deletion = true`
* `.github/workflows/opentofu.yml:57-61`

Problem: the apply runs unattended. Removing a `repo_*.tf` file, or a
typo in a module name without a `moved` block, makes OpenTofu destroy the
resources of that module. Today that means:

* The repo is deleted on GitHub, GitLab, Codeberg and SourceHut, with
  issues, pull requests and stars.
* With `enable_aws_account`, the AWS account is closed. A closed account
  can be reopened for 90 days. Flipping `enable_aws_account` to `false`
  does the same. No repo uses the feature yet.

Nothing in the code or the workflow asks for a second look.

Fix plan:

1. Decided: set `archive_on_destroy = true` on `github_repository`,
   `gitlab_project` and `gitea_repository`. All three providers have the
   argument at the pinned versions. A removed module then archives the
   repo. A real delete is done by hand in the forge.
2. SourceHut has no archive function. A destroy deletes the repo there.
   The repos are planned to move away from SourceHut. Until then, set
   `enable_sourcehut = false` in a first change and check the plan, or
   accept the delete.
3. After step 1, the tokens no longer need the right to delete repos.
   Remove it, see H1 step 4.
4. Account closing, recommended: a check between plan and apply that
   stops the job when the plan deletes an account. A run by
   `workflow_dispatch` with an input can confirm it.

   ```bash
   tofu show -json plan.file \
     | jq -e '[.resource_changes[]
         | select(.type == "aws_organizations_account")
         | select(.change.actions | index("delete"))] | length == 0'
   ```

   The same check can cover the repo resources.
5. The approval step of H1 covers all destroys as well.
6. Write the removal steps into the README: park the account, empty it,
   then remove it. Org L13 asks for the same for parking.

### M5 The module holds provider configurations

Where: `modules/repos/provider.tf:47-61`, providers `aws.replica` and
`aws.vending`.

Problem: the module `repos` is called 33 times and defines two provider
configurations itself. The OpenTofu docs say that a module called by
another module must not contain `provider` blocks. Two effects:

* Such a module is not compatible with `count`, `for_each` and
  `depends_on` on the `module` block.
* When a `module` block is removed, its provider configurations are
  removed with it. OpenTofu then cannot destroy the resources that used
  them. These are the six replica parameters of an SSH key, the AWS
  account and the stack instance. The run fails. The way that works
  today has two steps: first set the feature flags to `false`, apply,
  then remove the file. `repo_k3s-xlii-cc.tf:11-14` looks like that
  first step.

Source: <https://opentofu.org/docs/language/modules/develop/providers/>

Fix plan:

1. Move both `provider` blocks to `providers.tf` in the root. The role
   session name becomes one fixed value, `git-repo-mgmt`.
2. Declare the aliases in the module:

   ```hcl
   aws = {
     source                = "hashicorp/aws"
     version               = "6.28.0"
     configuration_aliases = [aws.replica, aws.vending]
   }
   ```

3. Pass them in every `module` block:

   ```hcl
   providers = {
     aws         = aws
     aws.replica = aws.replica
     aws.vending = aws.vending
   }
   ```

4. Run `tofu plan`. Expected: no changes. Not verified: that OpenTofu
   moves the existing resources to the new provider address without a
   replace. See open check C7.
5. After this, removing a repo file works in one step. Do M4 first.

### M6 Movable refs in both workflows

Where:

* `.github/workflows/opentofu.yml:34`, `37`, `43`, `52`
* `.github/workflows/mirror.yml:13`
* `build-helper-scripts/.github/workflows/mirror.yml:48`, `54-57`, `60`,
  `66`

Problem: this is org H4 and org M7 for this repo. Whoever can move one of
these refs runs code in a job that has the OIDC token of this repo. In
the OpenTofu job that code runs before the tokens are loaded and can
still assume `GitRepoMgmtRole`.

| File | Ref |
| --- | --- |
| `opentofu.yml` | `actions/checkout@v4` |
| `opentofu.yml` | `aws-actions/configure-aws-credentials@v4` |
| `opentofu.yml` | `opentofu/setup-opentofu@v1` |
| `opentofu.yml` | `wombelix/params2env@main` |
| `mirror.yml` | `wombelix/build-helper-scripts/.github/workflows/mirror.yml@main` |
| reusable mirror workflow | `actions/checkout@v7` |
| reusable mirror workflow | `aws-actions/configure-aws-credentials@v6` |
| reusable mirror workflow | `wombelix/params2env@main` |
| reusable mirror workflow | checkout of the default branch of `build-helper-scripts`, then `source git-mirror.sh` |

The two workflows of this repo also use different major versions of the
same actions.

Fix plan:

1. Pin every action to a full commit SHA, with the version as comment.
2. Pin `wombelix/params2env` to a release tag plus SHA. The `params2env`
   review records as X4 that `main` stays until its own items are done.
3. Pin the reusable workflow to a commit SHA in the callers.
4. In `build-helper-scripts`: the second checkout takes the default
   branch, so a pin in the callers does not pin `git-mirror.sh`. Check
   out the same commit as the workflow. Not verified: the context value
   that holds that commit for a reusable workflow.
5. Update the pins with a tool, see L9.
6. Apply H3 to `build-helper-scripts` and `params2env`. Both are managed
   here.

## Low findings

### L1 kms:Decrypt of the deploy key feature has no condition

Where: `modules/repos/aws_iam.tf:198-216`, statements
`KMSDecryptGitDeployKeyPrimary` and `KMSDecryptGitDeployKeyReplica`, and
`aws_iam.tf:138-169`, policy `SSMParameterReadAccess`.

Problem: the feature needs `kms:Decrypt` for one SecureString parameter.
The statements allow it on the backend key without a condition. That key
also encrypts all state objects and the client-side encrypted state. The
grant is what lets a mirror-only role read state in M1.

Second problem: `enable_aws_ssm_read` has no KMS statement.
`k8s-mgmt` stores a private SSH key as SecureString under
`/projects/k8s-mgmt/`. Its role can decrypt that parameter only because
it also has the deploy key feature. A fix of the first problem alone
breaks that read.

Parameter Store sends the encryption context `PARAMETER_ARN` with the ARN
of the parameter. Source:
<https://docs.aws.amazon.com/systems-manager/latest/userguide/secure-string-parameter-kms-encryption.html>

Fix plan:

1. Add the condition to both deploy key statements. Use the replica path
   in the replica statement.

   ```hcl
   condition {
     test     = "StringLike"
     variable = "kms:EncryptionContext:PARAMETER_ARN"
     values   = [local.ssm_git_deploy_key_path_primary]
   }
   ```

2. `kms:DescribeKey` has no encryption context and needs its own
   statement.
3. In the same change, add two KMS statements to the policy
   `SSMParameterReadAccess`, with `local.ssm_path_primary` and
   `local.ssm_path_replica` as condition values.
4. Test: run the mirror workflow in one repo and read the SSH key of
   `k8s-mgmt` with its role.
5. With H2 done, the deploy key statements are removed and only step 3
   stays.

### L2 State encryption is not enforced and the plan is not encrypted

Where: `terraform.tf:5-19`.

* The `state` block has no `enforced = true`. With it, OpenTofu refuses
  to work when the encryption setup is missing or turned off.
* There is no `plan` block. The file `plan.file` of the workflow is
  written without encryption. It holds the state data of the run. The
  file stays on the runner and is not uploaded, so the effect is small.
* `required_version` is `>= 1.8` in the root and `>= 1.11.2` in the
  module (`modules/repos/provider.tf:6`). The module uses ephemeral
  resources and write-only attributes. The workflow pins `1.11.2`. Set
  the root to the same lower bound.

Fix:

```hcl
state {
  method   = method.aes_gcm.dominik-wombacher
  enforced = true
}
plan {
  method   = method.aes_gcm.dominik-wombacher
  enforced = true
}
```

Source: <https://opentofu.org/docs/language/state/encryption/>. The role
already has `kms:GenerateDataKey` on the backend key.

### L3 AWS providers do not check the account ID

Where: `providers.tf:51-54` and `modules/repos/provider.tf:47-61`.

The default AWS provider takes whatever credentials are in the
environment. A local run with the wrong profile would create roles and
parameters in another account. The AWS provider has the argument
`allowed_account_ids` for this.

Fix: set `allowed_account_ids = [var.aws_account_id]` on the default and
the replica provider, and the management account ID on the vending
provider. Not verified against the docs of provider 6.28.0 in this
review. Do it together with M5.

### L4 SSH key handling

Where: `modules/repos/aws_ssh_key.tf`.

* Each private key is stored four times: in OpenSSH and in PEM format,
  in two regions. The mirror workflow reads the OpenSSH format only.
  Check who reads the PEM format and remove it if nobody does.
* A partial apply can leave mixed key pairs. The ephemeral key is
  created new in every run. Each parameter is written only when
  `aws_ssh_key_version` changes. If an apply fails after some of the
  twelve parameters were written, the next run creates another key and
  writes only the rest. Private key, public key and the two regions then
  do not belong together. Recovery: raise `aws_ssh_key_version` once
  more. Add this to the README.
* Rotation is half manual. A new version writes the new key pair to
  Parameter Store. The public key on the forges is added by hand
  (`README.md:246-247`), so mirroring fails until that is done. H2
  removes the manual step.
* The MD5 fingerprint parameter has no known reader. Remove it if open
  check C3 finds no use.
* All SSH keys are encrypted with the backend key. See M1 for what that
  means for the separation between repos.

### L5 repo_name is not checked against the name limits

Where: `modules/repos/variables.tf:27-30`, `modules/repos/locals.tf:34`,
`modules/repos/provider.tf:59`.

`repo_name` has no validation. It is used in three names with a limit of
64 characters:

| Name | Fixed part | Longest `repo_name` |
| --- | --- | --- |
| `GitHubOIDC-<repo>-ResourceAccess` | 26 | 38 |
| `<repo>-ProjectRole` | 12 | 52 |
| session `git-repo-mgmt-<repo>` | 14 | 50 |

Three repos have longer names today, with 40, 44 and 46 characters. All
three are archived and have no role. A role for them would fail at apply time, not
at plan time. The StackSet template also limits `RepoName` to
`^[a-zA-Z0-9._-]+$`.

Fix: add validations to `repo_name`.

```hcl
validation {
  condition     = !var.enable_aws_iam_role || length(var.repo_name) <= 38
  error_message = "With enable_aws_iam_role, repo_name must be at most 38 characters."
}

validation {
  condition     = can(regex("^[a-zA-Z0-9._-]+$", var.repo_name))
  error_message = "repo_name allows letters, digits, dot, underscore, hyphen."
}
```

This covers org L8. The session name limit is no longer needed after M5.

### L6 Cross-account assume allows every account ID

Where: `modules/repos/aws_iam.tf:228-243`, statement `CrossAccountAssume`.

The role may assume `<repo>-ProjectRole` in any account of the
organization. With `enable_aws_account` the module knows the one account
that is meant. The Projects SCP reserves the name `*-ProjectRole` for
StackSets (`infra-aws-org/cfn/scp.yaml:242`), so the effect is small.

Fix: when `enable_aws_account` is set, use the account ID in the
resource ARN. Keep the wildcard for repos that set
`enable_aws_cross_account_assume` alone.

```hcl
resources = [
  var.enable_aws_account
  ? "arn:${var.aws_partition}:iam::${aws_organizations_account.project[0].id}:role/${var.repo_name}-ProjectRole"
  : "arn:${var.aws_partition}:iam::*:role/${var.repo_name}-ProjectRole"
]
```

A parked account keeps this allow. Its `ProjectRole` is removed, so the
assume fails.

### L7 Workflow hardening

Where: `.github/workflows/opentofu.yml`.

* No `concurrency` group. Two pushes in a row start two runs. The state
  lock stops the second one with an error. A group makes it wait.

  ```yaml
  concurrency:
    group: opentofu
    cancel-in-progress: false
  ```

* No `timeout-minutes` on the job.
* `actions/checkout` keeps its token in the Git config of the workspace
  by default. Set `persist-credentials: false`. Check the input name in
  the docs of the pinned version.
* `.params2env.yaml:9` uses the format `github-env`. The `params2env`
  review has two High findings for that format, A2 and A3. They need a
  value with line breaks, which the tokens do not have. Raise the pin
  when they are fixed.
* No run without a push. Changes made by hand in a forge or in IAM stay
  unseen until the next push. To consider: a scheduled job that runs
  `tofu plan -detailed-exitcode` and fails on a difference.
* The repo is public, so the job logs are public. They show the plan
  with account IDs and role names. This is part of org L16.
* `permissions` is set on workflow level. With one job that is the same
  as job level. Move it to the job when a second job is added.

### L8 Checks are thin and do not run in CI

Where: `.pre-commit-config.yaml:37-42` and `.github/workflows/`.

* The OpenTofu hooks are `tofu_fmt` and `tofu_tflint`. There is no
  `tofu validate`.
* There is no `.tflint.hcl`. tflint runs with its built-in rules and
  without the AWS ruleset.
* No scanner for IaC security rules runs, for example Trivy or Checkov.
  Adding one is a new tool and needs a decision.
* The hooks run on the workstation only. The workflow applies whatever
  is pushed. This is org L7. Add a job that runs the hooks before the
  plan step, so a failed check stops the apply.
* The hook repos are pinned by tag. Tags can be moved. pre-commit
  accepts a commit SHA as `rev`.

Not verified: which hooks `tofuutils/pre-commit-opentofu` v2.2.2 offers
besides the two in use. Read its hook list first.

### L9 Providers are 11 months behind

Where: `providers.tf:5-32` and `modules/repos/provider.tf:5-45`.

| Provider | Pinned | Released | Latest on 2026-12-18 |
| --- | --- | --- | --- |
| `hashicorp/aws` | 6.28.0 | 2026-01-08 | 6.75.0 |
| `integrations/github` | 6.9.0 | 2025-12-05 | 6.13.0 |
| `gitlabhq/gitlab` | 18.7.0 | 2025-12-18 | 19.7.0 |
| `go-gitea/gitea` | 0.7.0 | 2025-06-10 | 0.8.1 |
| `hashicorp/tls` | 4.1.0 | not checked | not checked |
| `wombelix/sourcehut` | 1.0.1 | not checked | not checked |

Exact pins and a lock file with hashes are in place. What is missing is
a way to move the pins. Nothing in the repo updates providers, actions or
pre-commit hooks.

Fix: add one update tool that opens a pull request per update. It should
cover the GitHub Actions pins of M6 too. Not verified: which tool reads
the OpenTofu registry and updates `.terraform.lock.hcl`. Check Renovate
and Dependabot. The GitLab provider has a new major version. Read its
upgrade notes before the bump.

### L10 No branch protection on the mirrors

Where: `modules/repos/git_forges.tf:13-55`.

The mirrors are written by the deploy key of H2. Nothing in the code
protects `main` there. The mirror push needs no force, see H2.

* GitLab: `gitlab_branch_protection` has `allow_force_push` and
  `push_access_level`. Not verified: what GitLab sets by default for
  these projects and which access level a deploy key has. See open
  check C6.
* Codeberg: not verified if provider 0.7.0 has a resource for branch
  protection.
* SourceHut: no such function is known. The mirrors there are planned to
  be removed.

Good as it is: CI, container registry, packages and pages are turned off
for the GitLab projects (`git_forges.tf:34-53`). A pushed
`.gitlab-ci.yml` does not run.

### L11 Cleanup

* `modules/repos/.terraform.lock.hcl` and its `.license` file: OpenTofu
  uses the lock file of the root module only. This one comes from an
  init inside the module directory and differs from the root file.
  Remove both files and the trigger path in `opentofu.yml:16`.
* Defaults exist twice. `variables.tf:5-45` holds region, account ID,
  KMS key, bucket and table for the backend. `modules/repos/variables.tf:211-257`
  holds the same values as module defaults. The root does not pass them
  on. A change through `TF_VAR_...` as the README describes moves the
  backend and leaves the module on the old values. Pass the root
  variables to the module, or use one `locals` file.
* `variables.tf:23-27`: `aws_kms_name` holds a key ID. The module calls
  the same value `aws_kms_key_id`.
* `README.md:9` and `62-63` do not list SourceHut. The module creates
  repos there by default.
* `README.md:31-47` lists access keys as the way to log in and has no
  `SRHT_TOKEN`. The workflow uses OIDC.
* `README.md:246-247` describes the deploy key on account level. Update
  it with H2.
* `README.md`: add the facts of M4, M5 and L4 on removing a repo and on
  key rotation.
* `locals.tf:17-29`: the two maps repeat one expression four times. This
  is fine to read. No change needed.

## Findings in other reviews that name this repo

| Finding | Topic | Here |
| --- | --- | --- |
| Org H1, GitHub side | Ruleset and signed commits for `main` | H3 |
| Org H2 | State backend trusts role names from any org account | fix in `infra-automation` and `infra-aws-org` |
| Org H4 | A push to this repo controls vending, roles and tokens | H1, M6 |
| Org M7 | Mirror workflow uses a movable ref with an OIDC token | M3, M6 |
| Org L7 | Checks do not run in CI | L8 |
| Org L8 | Role name length, `<repo>-ProjectRole` | L5 |
| Org L13 | Parking process for accounts | M4 step 6 |
| Org L16 | Account and org IDs are public | L7, accepted or not is decided there |
| Automation H1 | Every repo role can read and overwrite the state of all repos | M1, M2, L1 |
| Automation M1 | `GitRepoMgmtRole` can create roles without the boundary | no change here |
| Automation M2 | OIDC trust of `GitRepoMgmtRole` | H1 step 3, M3 |
| Automation L3 | Lock table and native S3 locking | M2 |
| `params2env` A2, A3 | `github-env` format | L7 |
| `params2env` X3, X4, X6 | Mirror workflow | H2, M6 |

Notes:

* Automation M1 adds the condition `iam:PermissionsBoundary` to
  `iam:CreateRole`. This repo passes the boundary in
  `modules/repos/aws_iam.tf:59`, so no change is needed here.
* Automation M2 step 2 cited `locals.tf:296-303`. It was corrected to
  `locals.tf:46-53` on 2026-12-18.
* Org L13: a parked account keeps its cost. The module removes the stack
  instance and moves the account (`aws_account.tf:31-32`,
  `locals.tf:44`). It does not empty the account.

## Checked without finding

* All providers are pinned to an exact version. The root lock file holds
  hashes for all six.
* Private SSH keys come from an ephemeral resource and are written with
  write-only attributes. They are not in the state and not in the plan.
  Private keys are SecureString with the KMS key, public values are
  String.
* The trust policy compares `aud` and `sub` with `StringEquals` and a
  full ref. Every role gets the permissions boundary
  (`aws_iam.tf:59`) and a session limit of one hour.
* The second trust statement uses the path
  `aws-reserved/sso.amazonaws.com/`. Only Identity Center can create
  roles there.
* The module validates that a role has at least one feature, that
  `enable_aws_account` needs the role and the cross-account feature, and
  that an SSH key with a role has `enable_aws_ssm_read`.
* `CrossAccountAssume` has the condition `aws:ResourceOrgID`.
* The account gets the tag `ManagedBy`, which the vending policy
  requires. `ignore_changes` on `email` stops a replace of the account.
* The OpenTofu workflow has no `pull_request` trigger. Code from a fork
  does not run with the role. A run by `workflow_dispatch` on another
  branch gets another `sub` and cannot assume the role.
* The workflow permissions are `id-token: write` and `contents: read`.
* `params2env` masks each value in the log for the format `github-env`
  (`params2env/README.md:149-155`).
* The mirror script uses a fixed known hosts file
  (`build-helper-scripts/_global.sh:21`).
* `.gitignore` covers state files, `.tfvars` files and `.terraform/`.
* No secret in the repo. The gitleaks hook passes.

## Open checks

None of these commands was run. If a command fails on its syntax, check
it with `--help`.

C1, claim values, for H1, M3 and automation M2. Add a temporary step to
a test workflow that prints the claims of the OIDC token without the
signature. Run it once in a normal job and once through the reusable
mirror workflow. Remove it afterwards. Never print the full token.

```bash
curl -sS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" \
  | jq -r '.value | split(".")[1] | gsub("-";"+") | gsub("_";"/")
      | . + ("=" * ((4 - length % 4) % 4)) | @base64d | fromjson
      | {sub, repository_id, repository_owner_id, job_workflow_ref}'
```

C2, lock items, for M2. Run in the automation account.

```bash
aws dynamodb scan --table-name dominik-wombacher-iac-opentofu \
  --projection-expression LockID --region eu-central-1
```

C3, deploy key on the forges, for H2 and L4. Look in the settings of
GitLab, Codeberg and SourceHut where the public key from
`/projects/_git-deploy-key/ssh-public-key-openssh` is registered: user
account or single repos, read or write, and its last use. Search the
other repos for readers of `ssh-private-key-pem` and
`ssh-key-fingerprint-md5`.

C4, forge tokens, for H1. For each of the four tokens under `/secrets/`,
look up in the forge: type, scopes, repos it covers and expiry date.
Expected for GitHub after the fix: a fine-grained token for the managed
repos only.

C5, test of M1. The Identity Center admin role may assume the repo
roles. Expected today: the download works. Expected after the fix of
automation H1: access denied. Delete the file afterwards.

```bash
aws sts assume-role \
  --role-arn arn:aws:iam::992382418145:role/GitHubOIDC-dotfiles-ResourceAccess \
  --role-session-name review-m1
```

```bash
# with the credentials from the first command
aws s3api list-objects-v2 --bucket dominik-wombacher-iac-opentofu \
  --prefix opentofu-states/ --query 'Contents[].Key'
aws s3api get-object --bucket dominik-wombacher-iac-opentofu \
  --key opentofu-states/git-repo-mgmt/terraform.tfstate review-m1.tfstate
```

C6, branch rules today, for H3 and L10. Expected today: empty lists on
GitHub.

```bash
gh api repos/wombelix/git-repo-mgmt/rulesets
gh api repos/wombelix/git-repo-mgmt/branches/main/protection
glab api projects/wombelix%2Fgit-repo-mgmt/protected_branches
```

C7, plan after M5. Expected: no changes.

```bash
tofu init -input=false
tofu plan -input=false
```

C8, repo roles and their boundary. Expected: every role shows the ARN of
`GitRepoMgmtPermissionBoundary`, and the list has the 16 roles of this
repo and no other.

```bash
aws iam list-roles \
  --query "Roles[?starts_with(RoleName,'GitHubOIDC-')].RoleName" \
  --output text | tr '\t' '\n' | while read -r role; do
  aws iam get-role --role-name "$role" \
    --query "[Role.RoleName,Role.PermissionsBoundary.PermissionsBoundaryArn]" \
    --output text
done
```

## Suggested order of work

1. Run the open checks C1 to C6 and C8 and note the results in this
   file.
2. H3 for this repo, `infra-aws-org`, `infra-automation`,
   `build-helper-scripts` and `params2env`. Then for all other repos.
3. M6, pin all refs. Add the update tool of L9.
4. H1 steps 3 to 5.
5. Automation H1 in `infra-automation`, then M1, M2 and L1 here.
6. M3, then rotate the shared key (H2, interim step 4).
7. M4, then M5 with L3 and L5.
8. H2 target state. Decide the SourceHut order first.
9. Low findings, in any order.

## How the facts were verified

* The repo counts come from a `grep` for the feature flags in
  `repo_*.tf`: 32 repo files, 14 of them archived, 16 with
  `enable_aws_iam_role = true`, 16 with
  `enable_aws_ssm_read_git_deploy_key = true`, 1 with
  `enable_aws_opentofu_backend = true`, none with `enable_aws_account`
  or `enable_aws_cross_account_assume`.
* Provider arguments come from the provider docs of the pinned versions:
  `github_repository`, `github_repository_ruleset`,
  `github_actions_repository_permissions`,
  `github_workflow_repository_permissions` at v6.9.0, `gitlab_project`,
  `gitlab_branch_protection`, `gitlab_deploy_key` at v18.7.0,
  `gitea_repository`, `gitea_repository_key` at v0.7.0,
  `aws_organizations_account` at v6.28.0.
* Provider versions and release dates come from the OpenTofu registry,
  read on 2026-12-18.
* OpenTofu behavior comes from the docs of the v1.11 branch, through the
  links in M5 and L2.
* The SourceHut deploy key mutations come from
  <https://docs.sourcehut.org/git.sr.ht/>, read on 2026-12-18.
* Condition keys come from the public AWS service reference:

  ```bash
  curl -sS https://servicereference.us-east-1.amazonaws.com/v1/sts/sts.json \
    | jq '.Actions[] | select(.Name=="AssumeRoleWithWebIdentity")
        | .ActionConditionKeys'
  ```

* AWS documentation, through the links in each finding.

## Check commands

The repo defines its checks in `.pre-commit-config.yaml`: whitespace and
YAML hooks, markdownlint, REUSE, gitleaks, `tofu fmt`, tflint and
actionlint. The commit message hook is commitizen. Two hooks need
Docker.

```bash
pre-commit run --all-files
```

At the reviewed commit all hooks passed. Not run during the review: the
two whitespace fixers. Also passed, run by hand:

```bash
tofu fmt -check -recursive
tflint
tflint --chdir=modules/repos
```

Not run: `tofu validate` and `tofu plan`. Both need `tofu init` and AWS
access.

For a change to the OpenTofu code: run `tofu plan` with the forge tokens
and AWS credentials in the environment, and read the plan before the
push. The push to `main` applies it. Changes to trust policies and role
policies take effect at once for the repo they belong to. Test a change
of the module with one repo first.
