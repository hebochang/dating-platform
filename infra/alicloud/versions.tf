terraform {
  required_version = ">= 1.11.4, < 2.0.0"
  required_providers {
    alicloud = {
      source  = "aliyun/alicloud"
      version = "2.3.0"
    }
  }
}

provider "alicloud" {
  region = var.region
}
