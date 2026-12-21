#
# Copyright 2026 CodeMatters, Lda.
#
# Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
# except in compliance with the License. You may obtain a copy of the License at
#
# https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND,
# either express or implied. See the License for the specific language governing permissions
# and limitations under the License.
#

variable "project" {
  description = "The ID of the Google Cloud project where the Delivery server will be deployed."
  type        = string
}

variable "region" {
  description = "The GCP region to place the Delivery server resources in."
  type        = string
}

variable "zone" {
  description = "The GCP zone where the Delivery server VM must be placed."
  type        = string
}

variable "container" {
  description = "The full name of the Delivery server container image to run on the VM."
  type        = string
}

variable "port" {
  description = <<EOT
    The TCP port on which the Delivery server accepts gRPC connections.

    The module passes the port to the server as the `PORT` environment variable. It also
    opens the port in the firewall of the network it creates, but not in the existing
    network given in `subnetwork`.
  EOT
  type        = number
  default     = 8484
  validation {
    condition     = var.port == floor(var.port) && var.port >= 1 && var.port <= 65535
    error_message = "The `port` must be a TCP port number: a whole number from 1 to 65535."
  }
}

variable "vm_address" {
  description = <<EOT
    The static external IP address to give to the Delivery server VM, such as `203.0.113.10`.

    Reserve the address beforehand, for example with the `google_compute_address` resource,
    and pass the address itself.

    Required when `subnetwork` is omitted: the network that the module then creates has no
    other way in. Optional when `subnetwork` is given: without it, the VM has no external
    IP address and cannot be reached from the internet.
  EOT
  type        = string
  default     = null
}

variable "subnetwork" {
  description = <<EOT
    The name of an existing subnetwork to place the Delivery server VM in, such as
    `apps-europe-west1`. The subnetwork must be in `region`.

    When it is given, the module creates no VPC network, no subnetwork, and no firewall rules.
    It creates only the instance template and the VM. Allowing the applications to connect
    is then your job: see "Placing the server in an existing network" in the README.

    When it is omitted, the module creates the `delivery` VPC network, its subnetwork, and
    its firewall rules.
  EOT
  type        = string
  default     = null
  validation {
    condition     = var.subnetwork == null || can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", var.subnetwork))
    error_message = "The `subnetwork` must be the name of a subnetwork, such as `apps-europe-west1`, not its self link or ID. For a subnetwork in another project, give that project in `subnetwork_project`."
  }
}

variable "subnetwork_project" {
  description = <<EOT
    The ID of the project that the subnetwork given in `subnetwork` belongs to.

    Needed only for a subnetwork of a Shared VPC, which belongs to the host project of
    the Shared VPC. When it is omitted, the module looks for the subnetwork in `project`.
    The instance template and the VM are created in `project` in both cases.

    Can be given only together with `subnetwork`.
  EOT
  type        = string
  default     = null
}

variable "vm_internal_address" {
  description = <<EOT
    The internal IP address to give to the Delivery server VM, such as `10.0.0.10`.
    The address must be in the IP address range of the subnetwork given in `subnetwork`.

    Reserve the address beforehand, so that no other VM takes it, for example with the
    `google_compute_address` resource with `address_type = "INTERNAL"`, and pass the address
    itself.

    When it is omitted, Compute Engine picks a free address in the range of the subnetwork
    when it creates the VM. The VM keeps that address until it is deleted, and a new VM can
    get a different one. The `internal_ip_address` output gives the address in both cases.

    Can be given only together with `subnetwork`.
  EOT
  type        = string
  default     = null
  validation {
    condition     = var.vm_internal_address == null || can(regex("^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$", var.vm_internal_address))
    error_message = "The `vm_internal_address` must be an IPv4 address, such as `10.0.0.10`."
  }
}

variable "vm_machine_type" {
  description = "The GCE VM machine type to be used for the Delivery server."
  type        = string
  default     = "e2-highcpu-2"
}

variable "service_account_email" {
  description = <<EOT
    The email of an existing service account for the Delivery server VM to run as.

    The module creates no service account and grants no IAM roles. Create the account and
    grant it its roles outside the module, before the VM starts:
    - `roles/logging.logWriter` in the project, for the container logs to reach Cloud Logging;
    - `roles/artifactregistry.reader` on the repository of the container image, when the image
      is private.
  EOT
  type        = string
  validation {
    condition     = can(regex("^[^@/\\s]+@[^@/\\s]+\\.gserviceaccount\\.com$", var.service_account_email))
    error_message = "The `service_account_email` must be the email of a service account, such as `name@project.iam.gserviceaccount.com`."
  }
}

variable "env" {
  description = <<EOT
    Environment variables to set for the Delivery server.

    The variables the server reads, such as `MAX_INBOUND_MESSAGE_SIZE`, `SHARD_PROCESSING_TIMEOUT`,
    `USE_REDIS`, and `REDIS_HOST`, are described in the server documentation:
    https://github.com/SpineEventEngine/delivery/blob/master/server/README.md

    The variables set by the module from the `port` and `admin` inputs cannot be listed here.
  EOT
  type        = list(object({ name = string, value = string }))
  default     = []
  validation {
    condition = alltrue([
      for item in var.env :
      !contains(["PORT", "ADMIN_SERVER", "ADMIN_USERNAME", "ADMIN_PASSWORD", "MICRONAUT_SERVER_PORT"], item.name)
    ])
    error_message = "The `PORT`, `ADMIN_SERVER`, `ADMIN_USERNAME`, `ADMIN_PASSWORD`, and `MICRONAUT_SERVER_PORT` variables are set by the module from the `port` and `admin` inputs, and cannot be listed in `env`."
  }
}

variable "metadata" {
  type        = map(any)
  description = "Metadata to attach to the instance."
  default     = {}
}

variable "admin" {
  description = <<EOT
    Configuration for the Admin Server of the Delivery server image.
    The guide on how to provide sensitive data to the template and avoid passing it to the VCS:
    https://developer.hashicorp.com/terraform/tutorials/configuration-language/sensitive-variables#set-values-with-a-tfvars-file
  EOT
  sensitive   = true
  type = object({
    enabled  = bool
    port     = optional(number)
    login    = optional(string)
    password = optional(string)
  })
  validation {
    condition     = (var.admin.login != null && var.admin.password != null) || (var.admin.login == null && var.admin.password == null)
    error_message = "Impossible to set only `login` or `password`, both should be set."
  }
  validation {
    condition = var.admin.port == null ? true : (
      var.admin.port == floor(var.admin.port) && var.admin.port >= 1 && var.admin.port <= 65535
    )
    error_message = "The `port` of the Admin server must be a TCP port number: a whole number from 1 to 65535."
  }
  default = {
    enabled = false
  }
}
