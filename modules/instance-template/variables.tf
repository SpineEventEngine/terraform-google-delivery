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
  description = "The Google Cloud Project ID."
  type        = string
}

variable "region" {
  description = "The GCP region associated with the instance template."
  type        = string
}

variable "network" {
  description = <<EOT
    The name of the VPC network to attach the instances to.

    `null` when the Delivery module places the server in an existing subnetwork: Compute Engine
    then takes the network from the subnetwork.
  EOT
  type        = string
  default     = null
}

variable "subnetwork" {
  description = "The name of the subnetwork to attach the instances to."
  type        = string
}

variable "subnetwork_project" {
  description = <<EOT
    The ID of the project that the subnetwork belongs to.

    Users of the Delivery module do not set this input. The Delivery module always passes it:
    the value of its own optional `subnetwork_project` input, or `project` when that is omitted.

    This input has no default on purpose. The subnetwork is given by its name, so without
    the project, the Google provider would look for the subnetwork in the project of
    the `provider` block, which may be a different one.
  EOT
  type        = string
}

variable "container" {
  description = "The container that is going to be running inside the instance."
  type        = string
}

variable "env" {
  description = "Environment variables to set to a VM that runs container."
  type        = list(object({ name = string, value = string }))
  default     = []
}

variable "additional_metadata" {
  type        = map(any)
  description = "Additional metadata to attach to the instance."
  default     = {}
}

variable "service_account_email" {
  description = <<EOT
    The email of an existing service account for the instances to run as.

    The Delivery module passes its own `service_account_email` input here unchanged.
    This module creates no service account and grants no IAM roles.
  EOT
  type        = string
}

variable "image_project" {
  description = "The project of the GCE image."
  type        = string
  default     = "cos-cloud"
}

variable "image_family" {
  description = "The GCE image family to initialize instance template from. The last not-deprecated image is taken."
  type        = string
  default     = "cos-stable"
}

variable "machine_type" {
  description = "The GCE machine type for this instance template."
  type        = string
  default     = "e2-highcpu-2"
}
