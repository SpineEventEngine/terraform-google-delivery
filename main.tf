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

# This module declares no provider configuration of its own. It uses the `google` and
# `google-beta` configurations of the calling configuration, which lets callers use it
# with `count`, `for_each`, and `depends_on`, and destroy it cleanly. Every resource
# names its project explicitly, so the callers' configurations need not set one.

locals {
  # Whether the module creates the `delivery` network for the server. It does unless the
  # caller places the server in an existing subnetwork, given in `subnetwork`.
  ownNetwork = var.subnetwork == null

  # The subnetwork the VM is placed in, and the project that the subnetwork belongs to.
  #
  # For an existing subnetwork, the project is always passed on: for a subnetwork given by
  # its name, the Google provider would otherwise look for the subnetwork in the project of
  # the provider configuration, not in `var.project`. For the network that the module
  # creates, no project is passed, as before the `subnetwork` input existed, so that
  # the instance template and the VM of the existing deployments stay as they are.
  vmSubnetwork        = local.ownNetwork ? module.delivery_network[0].subnets[var.region] : var.subnetwork
  vmSubnetworkProject = local.ownNetwork ? null : coalesce(var.subnetwork_project, var.project)
}

# Init VPC network for the Delivery server instances, unless the server is placed in
# an existing subnetwork. In an existing network, the module creates no firewall rules,
# and leaves the default network tier of the project as it is.
module "delivery_network" {
  source = "./modules/network"
  count  = local.ownNetwork ? 1 : 0

  project = var.project
  regions = tolist([
    var.region
  ])
  vpc_name  = "delivery"
  grpc_port = var.port
  # The Admin server port is opened only when the Admin server is enabled.
  allow_ingres_tcp_ports = local.adminEnabled ? [local.adminServerPort] : []
}

locals {
  # The server reads the port of its gRPC endpoint from the `PORT` environment variable:
  # https://github.com/SpineEventEngine/delivery/blob/master/server/README.md
  portEnv = [
    { name = "PORT", value = tostring(var.port) }
  ]

  # The `admin` input is sensitive because of the password. Its `enabled` flag and `port`
  # decide which firewall rules exist, and Terraform requires such values to be non-sensitive.
  adminEnabled = nonsensitive(var.admin.enabled)
  adminPort    = try(nonsensitive(var.admin.port), null)
  # The port the Admin server listens on: the configured one, or the Micronaut default.
  adminServerPort = coalesce(local.adminPort, 8080)
  # The TCP ports the VM listens on: SSH, the Delivery server, and the Admin server when enabled.
  vmPorts = concat([22, var.port], local.adminEnabled ? [local.adminServerPort] : [])
  # Whether the login and the password are set. The validation of `admin` guarantees they
  # are set together.
  adminHasCredentials = nonsensitive(var.admin.login != null)

  # The flag is passed always, the settings only when the Admin server is enabled, so that
  # its credentials and port do not reach the VM while the server is off. The settings are
  # selected by non-sensitive conditions: comparing the credentials themselves would mark
  # the whole list, and with it the startup script, sensitive even when it carries no secret,
  # hiding its changes from the plan.
  adminEnv = concat(
    [{ name = "ADMIN_SERVER", value = tostring(local.adminEnabled) }],
    local.adminEnabled && local.adminHasCredentials ? [
      { name = "ADMIN_USERNAME", value = var.admin.login },
      { name = "ADMIN_PASSWORD", value = var.admin.password },
    ] : [],
    local.adminEnabled && local.adminPort != null ? [
      { name = "MICRONAUT_SERVER_PORT", value = tostring(local.adminPort) },
    ] : [],
  )
}

module "instance_template" {
  source = "./modules/instance-template"

  project = var.project
  region  = var.region
  # Compute Engine takes the network of an existing subnetwork from the subnetwork itself.
  network             = local.ownNetwork ? module.delivery_network[0].network : null
  subnetwork          = local.vmSubnetwork
  subnetwork_project  = local.vmSubnetworkProject
  container           = var.container
  machine_type        = var.vm_machine_type
  env                 = concat(var.env, local.portEnv, local.adminEnv)
  additional_metadata = var.metadata
  # The VM runs under the account given by the caller. Neither this module nor the instance
  # template module creates a service account or grants an IAM role.
  service_account_email = var.service_account_email
}

resource "google_compute_instance_from_template" "delivery-server" {
  name    = "delivery-server"
  project = var.project
  zone    = var.zone

  source_instance_template = module.instance_template.template.self_link

  network_interface {
    subnetwork         = local.vmSubnetwork
    subnetwork_project = local.vmSubnetworkProject
    # When `vm_internal_address` is omitted, Compute Engine picks a free address in the range
    # of the subnetwork.
    network_ip = var.vm_internal_address
    # The VM gets an external IP address only when the caller gives one.
    dynamic "access_config" {
      for_each = var.vm_address == null ? [] : [var.vm_address]
      content {
        nat_ip = access_config.value
      }
    }
  }

  # The container runs with `--network host`, and the launcher runs the Delivery server and
  # the Admin server as two threads of one JVM, so the two share the port space of the VM
  # with each other and with the SSH daemon. A port taken twice fails to bind at boot, and
  # nothing reports it to Terraform: the VM stays up without the Admin interface, or keeps
  # restarting the container when it is the Delivery server that lost the port.
  #
  # The check is a precondition rather than a `validation` of `var.port` or `var.admin`,
  # because validation across variables needs Terraform 1.9, while this module supports 1.3.
  # The checks of the network inputs below are preconditions for the same reason.
  lifecycle {
    precondition {
      condition     = length(distinct(local.vmPorts)) == length(local.vmPorts)
      error_message = "The `port`, the port of the Admin server, and the SSH port (22) must differ from each other."
    }

    # Without `subnetwork`, the server is alone in the network that the module creates, so
    # the applications can reach it only through its external IP address.
    precondition {
      condition     = var.subnetwork != null || var.vm_address != null
      error_message = "Either `vm_address` or `subnetwork` must be given. Without `subnetwork`, the module creates a network of its own for the server, and the applications can reach the server there only through the external IP address given in `vm_address`."
    }
    precondition {
      condition     = var.subnetwork != null || var.vm_internal_address == null
      error_message = "The `vm_internal_address` can be given only together with `subnetwork`. Without `subnetwork`, the module creates a network of its own for the server, and no application runs in that network to use the internal IP address."
    }
    precondition {
      condition     = var.subnetwork != null || var.subnetwork_project == null
      error_message = "The `subnetwork_project` can be given only together with `subnetwork`: it is the project that the subnetwork given in `subnetwork` belongs to."
    }

    # For a VM created from an instance template, the Google provider treats every setting
    # of the VM that the configuration leaves out as one to keep: it takes the setting from
    # the template for a new VM, and keeps the current one for an existing VM. So, when
    # `vm_address` is removed from the configuration of an existing VM, the VM keeps its
    # external IP address, and stays reachable from the internet. The check stops the plan
    # instead, and tells how to replace the VM. For a new VM, the external addresses are
    # unknown until the VM is created, and the check runs during `terraform apply`.
    postcondition {
      condition     = var.vm_address != null || length(self.network_interface[0].access_config) == 0
      error_message = "The VM has an external IP address, but `vm_address` is not given. Terraform does not remove the external IP address of an existing VM. To remove it, replace the VM with `terraform apply -replace=<address of the module block>.google_compute_instance_from_template.delivery-server`, for example `terraform apply -replace=module.delivery.google_compute_instance_from_template.delivery-server` for a module block named `delivery`."
    }
  }
}

# Deployments created with the `SpineEventEngine/spine-liquor/google` module keep their
# state mapped to the renamed addresses when they switch to this module. The VM and
# the network are still replaced, because their names changed, but Terraform then
# orders the replacement so that the old VM releases the static address before
# the new one claims it.
moved {
  from = module.liquor_network
  to   = module.delivery_network
}

moved {
  from = google_compute_instance_from_template.liquor-server
  to   = google_compute_instance_from_template.delivery-server
}

# The network became optional when the `subnetwork` input was added. With `count`, its
# address in the state gained the index `[0]`. This block tells Terraform that it is the same
# network, so that the existing deployments keep it instead of recreating it. Together with
# the block for `module.liquor_network` above, it also moves the network of the deployments
# created with the `spine-liquor` module.
moved {
  from = module.delivery_network
  to   = module.delivery_network[0]
}
