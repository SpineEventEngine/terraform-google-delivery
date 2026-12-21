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

output "server" {
  description = "The name of the created Delivery server VM."
  value       = google_compute_instance_from_template.delivery-server.name
}

output "ip_address" {
  description = <<EOT
    The external IP address of the Delivery server VM: the address given in `vm_address`.
    `null` when `vm_address` is omitted, and the VM has no external IP address.

    Reading this output makes the reader depend on the VM, so that the resources configured
    with the address of the server are created after the server itself.
  EOT
  value       = one(google_compute_instance_from_template.delivery-server.network_interface[0].access_config[*].nat_ip)
}

output "internal_ip_address" {
  description = <<EOT
    The internal IP address of the Delivery server VM: the address given in
    `vm_internal_address`, or, when it is omitted, the address that Compute Engine picked.

    Reading this output makes the reader depend on the VM, in the same way as `ip_address`.
  EOT
  value       = google_compute_instance_from_template.delivery-server.network_interface[0].network_ip
}

output "port" {
  description = "The TCP port on which the Delivery server accepts gRPC connections."
  value       = var.port
}

output "admin_port" {
  description = <<EOT
    The TCP port of the web interface of the Admin server: the `port` of the `admin` input,
    or `8080` when it is omitted. `null` when the Admin server is disabled.
  EOT
  value       = local.adminEnabled ? local.adminServerPort : null
}

output "network" {
  description = <<EOT
    The network the module created for the Delivery server: its name, and the subnetwork of
    every configured region. `null` when the server is placed in the existing subnetwork given
    in `subnetwork`, because the module then creates no network.
  EOT
  value       = one(module.delivery_network)
}
