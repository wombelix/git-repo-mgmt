# SPDX-FileCopyrightText: 2026 Dominik Wombacher <dominik@wombacher.cc>
#
# SPDX-License-Identifier: Apache-2.0

module "homelab" {
  source      = "./modules/repos"
  repo_name   = "homelab"
  description = "IaC and config management related to my homelab"

  enable_aws_iam_role                = true
  enable_aws_opentofu_backend        = true
  enable_aws_ssm_read                = true
  enable_aws_ssm_read_git_deploy_key = true
}
