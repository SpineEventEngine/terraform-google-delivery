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

# The tests plan the module with mocked providers, so they need no Google Cloud project.
# The provider mocks need Terraform 1.7 or newer, while the module itself supports 1.3.
#
# They check where the module places the VM, which IP addresses the VM gets, and that
# the module creates no network when it is given an existing subnetwork. Each run that
# expects a failure gives valid values to all other inputs, so that the failure comes
# from the check under test.

mock_provider "google" {}
mock_provider "google-beta" {}

variables {
  project               = "example-project"
  region                = "europe-west1"
  zone                  = "europe-west1-b"
  container             = "europe-docker.pkg.dev/spine-event-engine/containers/delivery-server:v0.24.0"
  service_account_email = "delivery-server@example-project.iam.gserviceaccount.com"
}

run "own_network_without_subnetwork" {
  command = plan
  variables {
    vm_address = "203.0.113.10"
  }
  assert {
    condition     = length(module.delivery_network) == 1
    error_message = "Without `subnetwork`, the module must create the `delivery` network."
  }
  assert {
    condition     = output.network.subnets["europe-west1"] == "delivery-europe-west1"
    error_message = "The `network` output must describe the network that the module creates."
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.network_interface[0].subnetwork == "delivery-europe-west1"
    error_message = "Without `subnetwork`, the VM must be placed in the subnetwork of the `delivery` network."
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.network_interface[0].subnetwork_project == "example-project"
    error_message = "The subnetwork of the `delivery` network must be looked up in `project`, not in the project of the provider configuration."
  }
  assert {
    condition     = output.ip_address == "203.0.113.10"
    error_message = "The `ip_address` output must carry the external IP address given in `vm_address`."
  }
}

run "existing_subnetwork_without_external_address" {
  command = plan
  variables {
    subnetwork = "apps-europe-west1"
  }
  assert {
    condition     = length(module.delivery_network) == 0
    error_message = "With `subnetwork`, the module must create no network, no subnetwork, and no firewall rules."
  }
  assert {
    condition     = output.network == null
    error_message = "With `subnetwork`, the `network` output must be `null`."
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.network_interface[0].subnetwork == "apps-europe-west1"
    error_message = "The VM must be placed in the subnetwork given in `subnetwork`."
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.network_interface[0].subnetwork_project == "example-project"
    error_message = "Without `subnetwork_project`, the subnetwork must be looked up in `project`."
  }
  assert {
    condition     = length(google_compute_instance_from_template.delivery-server.network_interface[0].access_config) == 0
    error_message = "Without `vm_address`, the VM must get no external IP address."
  }
  assert {
    condition     = output.ip_address == null
    error_message = "Without `vm_address`, the `ip_address` output must be `null`."
  }
}

run "existing_subnetwork_with_internal_address" {
  command = plan
  variables {
    subnetwork          = "apps-europe-west1"
    vm_internal_address = "10.20.0.5"
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.network_interface[0].network_ip == "10.20.0.5"
    error_message = "The VM must get the internal IP address given in `vm_internal_address`."
  }
  assert {
    condition     = output.internal_ip_address == "10.20.0.5"
    error_message = "The `internal_ip_address` output must carry the address given in `vm_internal_address`."
  }
  assert {
    condition     = output.ip_address == null
    error_message = "Without `vm_address`, the `ip_address` output must be `null`."
  }
}

run "existing_subnetwork_with_both_addresses" {
  command = plan
  variables {
    subnetwork          = "apps-europe-west1"
    vm_address          = "203.0.113.10"
    vm_internal_address = "10.20.0.5"
  }
  assert {
    condition     = length(module.delivery_network) == 0
    error_message = "With `subnetwork`, the module must create no network, even when `vm_address` is given."
  }
  assert {
    condition     = output.ip_address == "203.0.113.10"
    error_message = "The VM must keep the external IP address given in `vm_address` in an existing subnetwork."
  }
  assert {
    condition     = output.internal_ip_address == "10.20.0.5"
    error_message = "The VM must get the internal IP address given in `vm_internal_address` together with the external one."
  }
}

run "shared_vpc_subnetwork" {
  command = plan
  variables {
    subnetwork         = "apps-europe-west1"
    subnetwork_project = "host-project"
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.network_interface[0].subnetwork_project == "host-project"
    error_message = "The subnetwork must be looked up in the project given in `subnetwork_project`."
  }
  assert {
    condition     = google_compute_instance_from_template.delivery-server.project == "example-project"
    error_message = "The VM must stay in `project` when the subnetwork is in another project."
  }
}

run "neither_subnetwork_nor_external_address_rejected" {
  command         = plan
  expect_failures = [google_compute_instance_from_template.delivery-server]
}

run "internal_address_without_subnetwork_rejected" {
  command = plan
  variables {
    vm_address          = "203.0.113.10"
    vm_internal_address = "10.128.0.5"
  }
  expect_failures = [google_compute_instance_from_template.delivery-server]
}

run "subnetwork_project_without_subnetwork_rejected" {
  command = plan
  variables {
    vm_address         = "203.0.113.10"
    subnetwork_project = "host-project"
  }
  expect_failures = [google_compute_instance_from_template.delivery-server]
}

run "subnetwork_self_link_rejected" {
  command = plan
  variables {
    subnetwork = "projects/host-project/regions/europe-west1/subnetworks/apps-europe-west1"
  }
  expect_failures = [var.subnetwork]
}

run "internal_address_out_of_range_rejected" {
  command = plan
  variables {
    subnetwork          = "apps-europe-west1"
    vm_internal_address = "10.20.0.300"
  }
  expect_failures = [var.vm_internal_address]
}

run "internal_address_with_prefix_length_rejected" {
  command = plan
  variables {
    subnetwork          = "apps-europe-west1"
    vm_internal_address = "10.20.0.5/32"
  }
  expect_failures = [var.vm_internal_address]
}
