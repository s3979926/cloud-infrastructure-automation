terraform {
  backend "s3" {
    key = "portfolio/terraform.tfstate"
    region = "us-east-1"
    encrypt = true
    use_lockfile = true
  }
}
