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

# The tests run the module with mocked providers, so they need no Google Cloud project.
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

run "account_created" {
  command = plan
  assert {
    condition     = length(google_service_account.delivery-server) == 1
    error_message = "The module must create a service account when none is given."
  }
  assert {
    condition     = google_service_account.delivery-server[0].account_id == "delivery-server"
    error_message = "The created service account must be named `delivery-server`."
  }
  assert {
    condition     = google_service_account.delivery-server[0].project == "example-project"
    error_message = "The service account must be created in the project of the server."
  }
  assert {
    condition     = length(google_project_iam_member.delivery-server-log-writer) == 1
    error_message = "The created service account must be granted a role."
  }
  assert {
    condition     = google_project_iam_member.delivery-server-log-writer[0].role == "roles/logging.logWriter"
    error_message = "The created service account must be allowed to write logs."
  }
  assert {
    condition     = google_project_iam_member.delivery-server-log-writer[0].project == "example-project"
    error_message = "The role must be granted in the project of the server."
  }
}

# The upstream `instance_template` module fails the plan when the email of the account is
# unknown, so the email of the created account must be known at plan time.
run "created_account_email_known_at_plan" {
  command = plan
  assert {
    condition     = output.service_account_email == "delivery-server@example-project.iam.gserviceaccount.com"
    error_message = "The `service_account_email` output must carry the email of the created account."
  }
  assert {
    condition     = google_project_iam_member.delivery-server-log-writer[0].member == "serviceAccount:delivery-server@example-project.iam.gserviceaccount.com"
    error_message = "The role must be granted to the created account."
  }
}

run "given_account_used" {
  command = plan
  variables {
    service_account = { email = "runner@example-project.iam.gserviceaccount.com" }
  }
  assert {
    condition     = length(google_service_account.delivery-server) == 0
    error_message = "The module must not create a service account when one is given."
  }
  assert {
    condition     = length(google_project_iam_member.delivery-server-log-writer) == 0
    error_message = "The module must not grant roles to the given service account."
  }
  assert {
    condition     = output.service_account_email == "runner@example-project.iam.gserviceaccount.com"
    error_message = "The `service_account_email` output must carry the email of the given account."
  }
}

run "default_compute_account_accepted" {
  command = plan
  variables {
    service_account = { email = "123456789012-compute@developer.gserviceaccount.com" }
  }
  assert {
    condition     = output.service_account_email == "123456789012-compute@developer.gserviceaccount.com"
    error_message = "The Compute Engine default service account must be accepted."
  }
}

run "account_name_rejected" {
  command = plan
  variables {
    service_account = { email = "delivery-server" }
  }
  expect_failures = [var.service_account]
}

run "account_resource_name_rejected" {
  command = plan
  variables {
    service_account = { email = "projects/example-project/serviceAccounts/runner@example-project.iam.gserviceaccount.com" }
  }
  expect_failures = [var.service_account]
}

run "empty_account_rejected" {
  command = plan
  variables {
    service_account = { email = "" }
  }
  expect_failures = [var.service_account]
}

run "account_without_email_rejected" {
  command = plan
  variables {
    service_account = { email = null }
  }
  expect_failures = [var.service_account]
}
