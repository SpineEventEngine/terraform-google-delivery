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
    The external IP address of the Delivery server VM.

    Reading this output makes the reader depend on the VM, so that the resources configured
    with the address of the server are created after the server itself.
  EOT
  value       = google_compute_instance_from_template.delivery-server.network_interface[0].access_config[0].nat_ip
}

output "port" {
  description = "The TCP port on which the Delivery server accepts gRPC connections."
  value       = var.port
}

output "network" {
  description = "The network created for the Delivery server."
  value       = module.delivery_network
}

output "service_account_email" {
  description = <<EOT
    The email of the service account the Delivery server VM runs as: the one created by
    the module, or the one given in `service_account`.
  EOT
  value       = local.serviceAccountEmail
}
