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

mock_provider "google" {}
mock_provider "google-beta" {}

variables {
  project    = "example-project"
  region     = "europe-west1"
  zone       = "europe-west1-b"
  container  = "europe-docker.pkg.dev/spine-event-engine/containers/delivery-server:v0.24.0"
  vm_address = "203.0.113.10"
}

run "given_account_used_without_creating_one" {
  command = plan
  variables {
    service_account_email = "delivery-server@example-project.iam.gserviceaccount.com"
  }
  # The upstream `instance_template` module reports the account it creates, and reports
  # nothing when it creates none.
  assert {
    condition     = length(module.instance_template.template.service_account_info) == 0
    error_message = "The instance template module must create no service account."
  }
}

run "default_compute_account_accepted" {
  command = plan
  variables {
    service_account_email = "123456789012-compute@developer.gserviceaccount.com"
  }
  assert {
    condition     = length(module.instance_template.template.service_account_info) == 0
    error_message = "The Compute Engine default service account must be accepted."
  }
}

run "account_name_rejected" {
  command = plan
  variables {
    service_account_email = "delivery-server"
  }
  expect_failures = [var.service_account_email]
}

run "account_resource_name_rejected" {
  command = plan
  variables {
    service_account_email = "projects/example-project/serviceAccounts/delivery-server@example-project.iam.gserviceaccount.com"
  }
  expect_failures = [var.service_account_email]
}

run "empty_account_rejected" {
  command = plan
  variables {
    service_account_email = ""
  }
  expect_failures = [var.service_account_email]
}

run "null_account_rejected" {
  command = plan
  variables {
    service_account_email = null
  }
  expect_failures = [var.service_account_email]
}
