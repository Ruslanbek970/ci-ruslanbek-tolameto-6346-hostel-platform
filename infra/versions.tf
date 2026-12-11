terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Remote state: private, encrypted, versioned S3 bucket with native S3 locking
  # (created once by infra/bootstrap/create-state-bucket.sh).
  backend "s3" {
    bucket       = "ci-ruslanbek-tolameto-6346-tfstate"
    key          = "platform/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project   = var.prefix
      Theme     = var.theme
      ManagedBy = "terraform"
      Owner     = "Ruslanbek Tolametov"
    }
  }
}
