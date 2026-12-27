<!--
SPDX-FileCopyrightText: 2026 Dominik Wombacher <dominik@wombacher.cc>

SPDX-License-Identifier: Apache-2.0
-->

# Git repository management

OpenTofu based management of my git repositories on Github, Gitlab and Codeberg.

<!-- markdownlint-disable MD013 -->
[![REUSE status](https://api.reuse.software/badge/github.com/wombelix/git-repo-mgmt)](https://api.reuse.software/info/github.com/wombelix/git-repo-mgmt)
[![OpenTofu](https://github.com/wombelix/git-repo-mgmt/actions/workflows/opentofu.yml/badge.svg)](https://github.com/wombelix/git-repo-mgmt/actions/workflows/opentofu.yml)
[![Mirror](https://github.com/wombelix/git-repo-mgmt/actions/workflows/mirror.yml/badge.svg)](https://github.com/wombelix/git-repo-mgmt/actions/workflows/mirror.yml)
<!-- markdownlint-enable MD013 -->

## Table of Contents

* [Usage](#usage)
* [AWS IAM Role Integration](#aws-iam-role-integration)
* [AWS account per repository](#aws-account-per-repository)
* [SSH Key Generation](#ssh-key-generation)
* [Shared Git Deploy Key](#shared-git-deploy-key)
* [Existing repositories](#existing-repositories)
* [Source](#source)
* [Contribute](#contribute)
* [License](#license)

## Usage

To interact with AWS (S3 Backend and KMS encryption) and the various git forges,
the following Environment variables have to be set:

```text
AWS_REGION
AWS_ACCESS_KEY_ID
AWS_SECRET_ACCESS_KEY
GITEA_BASE_URL
GITEA_TOKEN
GITLAB_TOKEN
GITHUB_TOKEN
TF_VAR_aws_region
TF_VAR_aws_account_id
TF_VAR_aws_kms_name
TF_VAR_aws_s3_bucket
TF_VAR_project
```

By default, GitHub is used as the primary repository with mirrors on
Codeberg and Gitlab. To use a different platform as primary,
set the `primary_platform` variable:

```hcl
module "my-project" {
  source           = "./modules/repos"
  repo_name        = "my-project"
  description      = "My project description"
  primary_platform = "gitlab"
}
```

Supported primary platforms:
`github` (default), `gitlab`, `codeberg`.

To create a repository only on specific platforms,
use the `enable_*` variables:

```hcl
module "gitlab-only-repo" {
  source           = "./modules/repos"
  repo_name        = "gitlab-only-repo"
  description      = "A Gitlab only project"
  primary_platform = "gitlab"
  enable_github    = false
  enable_gitlab    = true
  enable_codeberg  = false
}
```

Or create a repository on Gitlab with mirror
on GitHub:

```hcl
module "gitlab-with-mirror" {
  source           = "./modules/repos"
  repo_name        = "my-project"
  description      = "Gitlab primary with Github mirror"
  primary_platform = "gitlab"
  enable_github    = true
  enable_gitlab    = true
  enable_codeberg  = false
}
```

All platforms are enabled through the variables
`enable_github`, `enable_gitlab`, `enable_codeberg`
by default (set to `true`).

To archive a repository, set the `archived` parameter:

```hcl
module "archived-repo" {
  source      = "./modules/repos"
  repo_name   = "old-project"
  description = "Legacy project no longer maintained"
  archived    = true
}
```

Archived repositories are read-only on GitHub, GitLab and Codeberg.
Also an `[ARCHIVED]` prefix is added to the description on all platforms.

## AWS IAM Role Integration

The `repo` module can create an AWS IAM role with GitHub OIDC trust for CI/CD workflows.
This enables GitHub Actions to assume the role without storing long-lived credentials.

```hcl
module "repo-with-aws" {
  source      = "./modules/repos"
  repo_name   = "my-project"
  description = "Project with AWS integration"

  # Enable IAM role (requires at least one feature below)
  enable_aws_iam_role         = true
  enable_aws_opentofu_backend = true  # OpenTofu state (S3, DynamoDB, KMS)
  enable_aws_ssm_read         = true  # Read SSM parameters at /projects/{repo_name}/*
  enable_aws_cross_account_assume = false
}
```

Available IAM features, all disabled by default:

* `enable_aws_opentofu_backend` - Grants access to S3 state bucket,
  DynamoDB lock table, and KMS encryption key
* `enable_aws_ssm_read` - Grants read access to SSM parameters
  under `/projects/{repo_name}/*`
* `enable_aws_cross_account_assume` - Allows assuming
  `{repo_name}-ProjectRole` in organization accounts

## AWS account per repository

The `repo` module can create an AWS account for a repository, in the Projects
OU of the organization:

```hcl
module "repo-with-account" {
  source      = "./modules/repos"
  repo_name   = "my-project"
  description = "Project with its own AWS account"

  enable_aws_iam_role             = true
  enable_aws_cross_account_assume = true
  enable_aws_account              = true
}
```

It creates:

* the account, named after the repository and tagged
  `ManagedBy: git-repo-mgmt`
* `{repo_name}-ProjectRole` in the account, through the `ProjectRole`
  StackSet in the management account
* the GitHub Actions variables `AWS_ACCOUNT_ID` and `AWS_PROJECT_ROLE_ARN`

The pipeline assumes `GitHubOIDC-{repo_name}-ResourceAccess` first, then
`{repo_name}-ProjectRole` in the account.

* `aws_account_parked = true` removes the ProjectRole and moves the account
  to the Suspended OU, where all actions are denied. Stored data and KMS keys
  keep costing money there. Delete them before you park the account.
* Removing `enable_aws_account` removes the ProjectRole and closes the
  account.

The GitHub token needs write access to Actions variables.

The management account side is in infra-aws-org, the role used for vending
in infra-automation.

## SSH Key Generation

Generate SSH keys stored in AWS SSM Parameter Store.
Keys are created using OpenTofu ephemeral resources, ensuring private keys
never appear in state files or plan output.

```hcl
module "repo-with-ssh-key" {
  source      = "./modules/repos"
  repo_name   = "my-project"
  description = "Project with SSH key for deployments"

  # Enable SSH key generation
  enable_aws_ssh_key    = true
  aws_ssh_key_algorithm = "ED25519"  # or "RSA" for 4096-bit RSA
  aws_ssh_key_version   = 1          # Increment to rotate key

  # Required when using with IAM role
  enable_aws_iam_role = true
  enable_aws_ssm_read = true
}
```

Keys are stored at:

* `/projects/{repo_name}/ssh-private-key-openssh` - Private key in OpenSSH
  format (SecureString, KMS encrypted)
* `/projects/{repo_name}/ssh-private-key-pem` - Private key in PEM format
  (SecureString, KMS encrypted)
* `/projects/{repo_name}/ssh-public-key-openssh` - Public key in OpenSSH
  format (String)
* `/projects/{repo_name}/ssh-public-key-pem` - Public key in PEM format
  (String)
* `/projects/{repo_name}/ssh-key-fingerprint-md5` - MD5 fingerprint (String)
* `/projects/{repo_name}/ssh-key-fingerprint-sha256` - SHA256 fingerprint
  (String)

Keys are replicated to both primary (eu-central-1) and replica (eu-west-1) regions.

To rotate a key, increment `aws_ssh_key_version`:

```hcl
aws_ssh_key_version = 2  # Triggers key regeneration
```

## Shared Git Deploy Key

A shared SSH deploy key is used for mirroring repositories from GitHub
to other platforms (GitLab, Codeberg). Meant as temporary solution,
to be replaced with a ssh deploy key per repo at a later point.
Leverages the existing `aws_ssh_key.tf` implementation, to store the ssh private
and public key und `/projects/_git-deploy-key/ssh-*` in SSM param store.

Repos that need to read this key set `enable_aws_ssm_read_git_deploy_key` to
`true`.

```hcl
module "my-project" {
  source      = "./modules/repos"
  repo_name   = "my-project"
  description = "Project with access to git deploy key"

  enable_aws_iam_role                = true
  enable_aws_ssm_read_git_deploy_key = true
}
```

The public key must be added manually once to all target platforms on an
account level.

## Existing repositories

To manage already existing repositories, use
`tofu import 'module.<modulename>.<resource>[0]' <resourcename>`, example:
`tofu import 'module.tmp-opentofu-test-repo.github_repository.github[0]' tmp-opentofu-test-repo`

## Source

The primary location is:
[github.com/wombelix/git-repo-mgmt](https://github.com/wombelix/git-repo-mgmt)

Mirrors are available on
[Codeberg](https://codeberg.org/wombelix/git-repo-mgmt) and
[Gitlab](https://gitlab.com/wombelix/git-repo-mgmt).

## Contribute

Pick the platform you prefer and are most comfortable with.

Provide feedback, open an issue or create a pull / merge request.

## License

Unless otherwise stated: `Apache 2.0`

All files contain license information either as a
`header comment` or a `corresponding .license` file.

[REUSE](https://reuse.software) from the [FSFE](https://fsfe.org/)
is implemented to verify license and copyright compliance.
