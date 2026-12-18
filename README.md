Spine Delivery Terraform module
----------

This repository holds a reusable Terraform module which creates the Delivery Server infrastructure.

The module is configured with the GCE environment details alongside the Delivery Server container image,
the VM IP address, and the service account the VM runs under.

Following the best practices, the Delivery server will reside in its own VPC and region.

When working with App Engine applications, consider picking up a region close to the App Engine
apps location.

Requirements
----------

The module requires Terraform `1.3.0` or newer, and the `google` and `google-beta` providers from
`6.28.0` up to, but not including, `8.0.0`. The upper bound is set by the Google-maintained modules
this module builds upon, which are also the reason `google-beta` is needed. Terraform selects a matching provider during `terraform init`, so the constraints
only need declaring in your configuration if you want to narrow them further.

The module declares no provider configuration of its own and uses the `google` and `google-beta`
configurations of your root configuration, as the example below shows. Terraform reads Google Cloud
credentials through [Application Default Credentials][adc]. On a workstation,
`gcloud auth application-default login` provides them.

The module creates no service account and grants no IAM roles. It runs the VM under the existing
account whose email is given in `service_account_email`, so the identity running Terraform needs,
besides the Compute Engine permissions, the Service Account User role
(`roles/iam.serviceAccountUser`) on that account. See [Service account](#service-account) for
the roles the account itself needs.

The tests in the `tests` directory run with `terraform test` after `terraform init -backend=false`,
which installs the providers and registers the modules the tests refer to. They mock the
providers, so they need no Google Cloud project, but they need Terraform `1.7.0` or newer,
which introduced the provider mocks. The module itself keeps the requirement above.

Deployment configuration
----------

The Delivery module has the following inputs available for configuring the deployment and the server itself:

Below you will find a complete configuration example.

Some values that are used several times in the main configuration are declared as Terraform variables in a separate
`variables.tf` file.

`variables.tf`:
```terraform
variable "project" {
  type = string
  description = "Identifier of the GCP project where Terraform should perform the deployment."
  default = ""   # Should be set to your project in which the Delivery server will be deployed.
}

variable "region" {
  type = string
  description = "GCP region to place resources in."
  default = ""   # Should be set to the region in which the Delivery server will be deployed [1].
}

variable "zone" {
  type = string
  description = "GCP zone to place resources in."
  default = ""   # Should be set to the zone in which the Delivery server will be deployed [1].
}
```
**[1]** To get more info about GCP zones and regions please refer to the [docs][regions-zones].

`delivery.tf`:
```terraform
terraform {
  required_version = ">= 1.3.0"

  required_providers {
    google = {   # The module was tested with the `7.46` line of the “google” providers.
      source  = "hashicorp/google"
      version = "~> 7.46"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 7.46"
    }
  }
}

provider "google" {   # Enables the “google” provider.
  project = var.project   # Refers to the “project” variable in the `variables.tf` file.
}

provider "google-beta" {   # Enables “google-beta” provider to allow required submodules.
  project = var.project   # Refers to the “project” variable in the `variables.tf` file.
}

resource "google_compute_address" "delivery-ip" {   # IP the main application will use to connect to the Delivery server. 
  name        = "my-delivery-ip"   # Choose the name you'd like.
  description = "The public static IP address of the Delivery server."
  region      = var.region   # Refers to the “region” variable in the `variables.tf` file.

  lifecycle {   # Configures the address not to be destroyed and recreated in the future deployments.
    prevent_destroy = true
  }
}

resource "google_service_account" "delivery" {   # The identity the Delivery server VM runs under.
  project    = var.project   # Refers to the “project” variable in the `variables.tf` file.
  account_id = "delivery-server"   # Choose the name you'd like.
}

resource "google_project_iam_member" "delivery-log-writer" {   # Lets the VM send the container logs to Cloud Logging.
  project = var.project
  role    = "roles/logging.logWriter"
  member  = google_service_account.delivery.member
}

module "delivery" {
  source     = "SpineEventEngine/delivery/google"
  version    = "0.24.0"   # Version of the `delivery` Terraform module.
  project    = var.project   # Refers to the “project” variable in the `variables.tf` file.
  region     = var.region   # Refers to the “region” variable in the `variables.tf` file.
  zone       = var.zone   # Refers to the “zone” variable in the `variables.tf` file.
  container  = "europe-docker.pkg.dev/spine-event-engine/containers/delivery-server:v0.24.0"   # The Delivery server image to deploy [2].
  port       = 8484   # Port on which the Delivery server accepts gRPC connections. Optional parameter; `8484` when omitted.
  vm_address = google_compute_address.delivery-ip.address   # Refers to the `delivery-ip` resource that 
                                                          # we've configured in this file above.
  vm_machine_type = "e2-highcpu-2"   # Type of the GCE instance [3]. Optional parameter.
  metadata = {}   # Metadata to set to the GCE instance running the Delivery server [4]. Optional parameter.
  env        = [   # Environment variables to set to the container [5]. Optional parameter.
    {
      name  = "MAX_INBOUND_MESSAGE_SIZE"   # [6].
      value = "33554432" // 32 MiB
    },
    {
      name  = "SHARD_PROCESSING_TIMEOUT"   # [7].
      value = "30" // 30 seconds
    }
  ]
  admin = {   # Configuration of the Admin server [8].
    enabled = true
    port = 8181   # Port on which the Admin server web interface will be available. Optional parameter; `8080` when omitted.
    login = "admin"   # Login to the Delivery Admin web interface [9]. Optional parameter.
    password = "admin"   # Password to the Delivery Admin web interface [9]. Optional parameter.
  }
  service_account_email = "${google_service_account.delivery.account_id}@${var.project}.iam.gserviceaccount.com"   # The account the VM runs under [10].
  depends_on = [google_project_iam_member.delivery-log-writer]   # Grants the role before the VM is created [10].
}
```
**[2]** The Delivery server is distributed as a Docker image on the public Google Artifact Registry.
Every release is tagged `v<version>`, and the `latest` tag follows the `master` branch of the
[`delivery`][delivery-repo] repository. Pin a release tag in production, so that a reboot of the VM
does not pull a different server. Delivery server release `v0.24.0` breaks compatibility with the
`0.9.x` clients because it renames the gRPC services of the server. See the
[release notes][delivery-release] before upgrading.

**[3]** This parameter allows to set the machine type that will be running the Delivery server. By default, the value
is set to `e2-highcpu-2`([machine description][e2-machine]) so this parameter may be safely deleted if you don't want 
to modify it. To get more info on available machine types for GCE instances please refer 
to the [docs][gce-machine-resource].

**[4]** To get more info on the metadata for GCE instances please refer to the [google platform docs][instance-metadata].

**[5]** The parameter allows to set environment variables to the container (not to the instance running the container),
those environment variables will be available for the JVM running the Delivery server and to the Delivery server application itself.
The parameter is optional and can be safely removed if you don't need to set any environment variables.
The variables the server reads, including the storage mode ones such as `USE_REDIS` and `REDIS_HOST`,
are described in the [server documentation][server-readme]. The module sets `PORT` from the `port`
input, and the Admin server variables from the `admin` block; a configuration listing any of them
here fails the validation.

**[6]** This environment variable is checked by the Delivery server to modify the `gRPC` inbound message size parameter.
By default, gRPC allows 4 MB of the max inbound message size. If your payload may exceed this default value
it's recommended to set a custom value using this parameter.

**[7]** This environment variable is checked by the Delivery server and configures the stale shards auto release procedure.
This procedure allows picking up already occupied shard if one is considered stale. If a gap between a time when
the shard was picked last time and current time is equal to or more than `SHARD_PROCESSING_TIMEOUT`, the session
is considered stale and can be picked up again. The check is performed when a session is asked for picking up.

**[8]** This block configures the Admin server web interface that allows real-time monitoring of the shard processing
on the server. By default, this option is disabled, and the firewall opens the Admin server port only when it is enabled.
The login, password, and port reach the container only when it is enabled, too.

**[9]** The Delivery server image accepts `admin` as both the default login and the default password. Even though these
parameters are optional and have default values we recommend to set your own `login` and `password`. The instruction
of how to set sensitive values to the Terraform configuration is available in the [docs][tfvars].

**[10]** The service account the VM runs under. This input is required. The module does not
create the account and does not grant it any roles, so the example does both itself: it creates
`google_service_account.delivery` and grants it the Logs Writer role. `depends_on` makes
Terraform complete the grant before it creates the VM. The email is assembled from the account ID
and the project rather than read from `google_service_account.delivery.email`, because that
attribute is known only after the account is created. The Google-maintained module that this
module builds upon cannot plan with an unknown email since its version `15.4.1` (see
the [upstream issue][vm-issue-602]). See [Service account](#service-account) for what the account
needs, and for what happens when something is missing.

Service account
----------

Every Compute Engine VM runs under a service account: the Google Cloud identity that programs
on the VM use when they call Google Cloud APIs. The Delivery server VM runs under the service
account whose email you give in the required `service_account_email` input.

**The module does not create the service account, and it does not grant the account any IAM
roles.** Preparing the account is your job. Before you apply the module, you must:

1. Create the service account, or choose an existing one.
2. Grant the account the roles listed in the table below.
3. Make sure that the identity running Terraform has the Service Account User role
   (`roles/iam.serviceAccountUser`) on the account. Compute Engine requires it to attach
   the account to the VM.
4. Pass the email of the account in `service_account_email`.

The example above does all four in the same configuration as the module.

### The roles to grant

| Role                                                       | Grant it on                                            | When it is needed                                                        | What happens if it is missing                                                                                                                            |
|------------------------------------------------------------|--------------------------------------------------------|--------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------|
| Logs Writer (`roles/logging.logWriter`)                    | The project.                                           | Always.                                                                  | The server runs, but its logs never reach Cloud Logging. Neither Terraform nor the server reports this.                                                  |
| Artifact Registry Reader (`roles/artifactregistry.reader`) | The Artifact Registry repository that holds the image. | Only for a private image. The published Delivery server image is public. | The VM cannot download the image, so the server never starts. `terraform apply` still succeeds, because Terraform does not wait for the server to start. |

The account needs no other roles, because the server itself calls no Google Cloud APIs. Do not
give it more: the VM has the `cloud-platform` access scope, so any program on the VM, and anyone
who logs in to it, can act with every role of the account. For the same reason, prefer
an account dedicated to the Delivery server over the Compute Engine default service account,
which in many projects holds the Editor role over the whole project.

### Granting the roles in time

Grant the roles before Terraform creates the VM, because the VM downloads the image and starts
sending logs as soon as it boots. When the grants are in the same configuration as the module,
make the module depend on them, so that Terraform creates them first. For a private image, the
example above gains the following:

```terraform
resource "google_artifact_registry_repository_iam_member" "delivery-image-reader" {
  project    = "my-images-project"   # The project, location, and name of the image repository.
  location   = "europe"
  repository = "my-containers"
  role       = "roles/artifactregistry.reader"
  member     = google_service_account.delivery.member
}

module "delivery" {
  # ...
  depends_on = [
    google_project_iam_member.delivery-log-writer,
    google_artifact_registry_repository_iam_member.delivery-image-reader,
  ]
}
```

### When something is missing

Neither Terraform nor the module can check the roles of the account: the module checks only that
`service_account_email` looks like the email of a service account. A missing role shows up only
once the VM runs:

- **Logs Writer was missing.** Grant the role. The logs reach Cloud Logging once the role takes
  effect, usually within a few minutes; the logs written before that may be missing. Meanwhile,
  the output of the server is on the VM: connect to it over SSH and run
  `sudo docker logs delivery-server`.
- **Artifact Registry Reader was missing.** Grant the role, and then restart the VM, for example
  with `gcloud compute instances reset delivery-server --zone <zone>`. The VM downloads the image
  only when it boots. It does so on every boot, so removing the role later stops the server
  at the next restart of the VM. The download error is in the output of the startup script:
  `gcloud compute instances get-serial-port-output delivery-server --zone <zone>`.

Two other mistakes make `terraform apply` fail, with an error from Compute Engine, when it creates
the instance template or the VM: an email of an account that does not exist, and an identity
running Terraform without the Service Account User role on the account.

### How the email reaches the VM

Three Terraform modules take part, and only the first one is meant for you:

1. **The Delivery module**, in the root of this repository, which you call as
   `SpineEventEngine/delivery/google`. You give it `service_account_email`.
2. **The internal [`instance-template`](modules/instance-template) module.** The Delivery module
   passes `service_account_email` to it unchanged.
3. **The Google-maintained [`instance_template`][vm-instance-template] module**, which creates
   the instance template, the blueprint that Compute Engine creates the VM from. The internal module
   passes it the email as `service_account.email`, together with the `cloud-platform` scope.

The Google-maintained module creates a service account of its own unless told otherwise. The
internal module tells it otherwise, with `create_service_account = false`. As a result, none of
the three modules creates a service account.

Outputs
----------

| Output       | Description                                                                      |
|--------------|----------------------------------------------------------------------------------|
| `server`     | The name of the created Delivery server VM.                                      |
| `ip_address` | The external IP address of the VM.                                               |
| `port`       | The port on which the Delivery server accepts gRPC connections.                  |
| `network`    | The created VPC network: its name and the subnetwork of every configured region. |

`ip_address` and `port` together give the address at which the main application reaches the
server. Reading `ip_address` also makes the reader depend on the VM, so that the resources
configured with the address of the server are created after the server itself:

```terraform
module "app" {
  # ...
  delivery_server = "${module.delivery.ip_address}:${module.delivery.port}"
}
```

Upgrading from `0.24.0`
----------

The `service_account_email` input is new, and it is required, so you must add it to your
configuration. Version `0.24.0` ran the VM under the Compute Engine default service account,
which the module looked up by itself. The module no longer does that, and `terraform plan` fails
until the input is set. Choose one of the following:

- **Run the VM under a dedicated account.** Create the account, grant it the roles described
  in [Service account](#service-account), and pass its email, as the example above does.
  The instance template changes with the account, so the VM is replaced once during the upgrade,
  with a downtime while that happens. The static IP address is declared outside the module
  and is kept.
- **Keep the default service account.** Pass its email,
  `PROJECT_NUMBER-compute@developer.gserviceaccount.com`, where `PROJECT_NUMBER` is the number of
  your project. The instance template keeps its settings, so the VM is not replaced, and the VM
  keeps all the access of that account.

Upgrading from `0.11.0`
----------

Version `0.12.0` passes the `PORT` environment variable to the server, which changes the startup
script of the VM. The VM is therefore replaced once during the upgrade, even when `port` keeps
its default, with a downtime while that happens. The static IP address is declared outside
the module and is kept.

The `PORT`, `ADMIN_SERVER`, `ADMIN_USERNAME`, `ADMIN_PASSWORD`, and `MICRONAUT_SERVER_PORT`
variables are now set by the module only. A configuration listing any of them in `env` fails
the validation; move the values to the `port` and `admin` inputs.

Migrating from the `spine-liquor` module
----------

A deployment created with `SpineEventEngine/spine-liquor/google` can switch the `source` of its
module block to `SpineEventEngine/delivery/google` and run `terraform plan`. The module carries
`moved` blocks for the renamed VM and network, so Terraform recognizes the existing resources and
plans their replacement rather than an unrelated creation. Expect the VM and the network to be
recreated under the new names, with a downtime while that happens. The static IP address is
declared outside the module and is kept.

[adc]: https://cloud.google.com/docs/authentication/application-default-credentials
[delivery-release]: https://github.com/SpineEventEngine/delivery/releases/tag/v0.24.0
[delivery-repo]: https://github.com/SpineEventEngine/delivery
[e2-machine]: https://cloud.google.com/compute/docs/general-purpose-machines#e2_machine_types_table
[gce-machine-resource]: https://cloud.google.com/compute/docs/machine-resource
[instance-metadata]: https://cloud.google.com/compute/docs/metadata/overview
[regions-zones]: https://cloud.google.com/compute/docs/regions-zones
[server-readme]: https://github.com/SpineEventEngine/delivery/blob/master/server/README.md
[tfvars]: https://developer.hashicorp.com/terraform/tutorials/configuration-language/sensitive-variables#set-values-with-a-tfvars-file
[vm-instance-template]: https://registry.terraform.io/modules/terraform-google-modules/vm/google/latest/submodules/instance_template
[vm-issue-602]: https://github.com/terraform-google-modules/terraform-google-vm/issues/602
