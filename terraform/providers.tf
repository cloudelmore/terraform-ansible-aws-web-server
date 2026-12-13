provider "aws" {
  region = var.region

  # Every resource gets these tags automatically
  default_tags {
    tags = {
      Project   = var.project_name
      ManagedBy = "Terraform"
    }
  }
}
