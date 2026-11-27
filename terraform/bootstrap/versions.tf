terraform {
  # 1.10: first version with S3 native locking (use_lockfile).
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.72"
    }
  }

  # No backend block: this module keeps its state in a local file (chicken-and-egg).
}

provider "aws" {
  region = var.region
}
