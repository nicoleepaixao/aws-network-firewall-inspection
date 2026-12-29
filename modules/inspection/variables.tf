variable "name" {
  description = "Prefix for every resource."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR of the inspection VPC. Must be a /16."
  type        = string
  default     = "10.100.0.0/16"
}

variable "availability_zones" {
  description = "Zones that get a firewall endpoint and a NAT gateway."
  type        = list(string)
}

variable "spokes" {
  description = "Workload VPCs that send their traffic through inspection."
  type = map(object({
    vpc_id     = string
    cidr_block = string
    subnet_ids = list(string)
  }))
}

variable "allowed_domains" {
  description = "Domains reachable over HTTP and TLS. A leading dot matches subdomains."
  type        = list(string)
}

variable "log_retention_days" {
  type    = number
  default = 365
}

variable "delete_protection" {
  type    = bool
  default = true
}
