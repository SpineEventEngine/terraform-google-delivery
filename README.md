Spine Delivery Terraform module
----------

This repository holds a reusable Terraform module which creates the Delivery Server infrastructure.

The module is configured with the GCE environment details alongside the Delivery Server container image,
the VM IP address, and the service account the VM runs under.

The module places the server in one of two ways:

- **In a network of its own,** the default. The module creates a VPC network for the server and
  gives the VM the static external IP address passed in `vm_address`. The applications connect
  to the server over the internet.
- **In an existing subnetwork,** passed in `subnetwork`, such as a subnetwork of the network that
  the applications run in. The module creates no network and no firewall rules there. The VM can
  have an internal IP address only, so that the applications connect to it inside the network,
  and the server is not reachable from the internet. See
  [Placing the server in an existing network](#placing-the-server-in-an-existing-network).

When working with App Engine applications, consider picking up a region close to the App Engine
apps location. App Engine applications can also use the internal IP address of the server: see
[Which applications can use the internal IP address](#which-applications-can-use-the-internal-ip-address).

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

The module creates everything in the project given in its `project` input, and does not use
the `project` of your `provider` blocks. The two may differ, and your `provider` blocks may name
no project at all, so one configuration can deploy Delivery servers to several projects with
the same `provider` blocks. Your own resources that name no project, such as
`google_compute_address` in the example below, still use the one of the `provider` block.

The module creates no service account and grants no IAM roles. It runs the VM under the existing
account whose email is given in `service_account_email`, so the identity running Terraform needs,
besides the Compute Engine permissions, the Service Account User role
(`roles/iam.serviceAccountUser`) on that account. See [Service account](#service-account) for
the roles the account itself needs. To place the server in a subnetwork of a Shared VPC, the
identity running Terraform also needs the Compute Network User role (`roles/compute.networkUser`):
see [Shared VPC](#4-for-a-shared-vpc-give-the-host-project-and-the-role-to-use-its-subnetwork).

The tests in the `tests` directory run with `terraform test` after `terraform init -backend=false`,
which installs the providers and registers the modules the tests refer to. They mock the
providers, so they need no Google Cloud project, but they need Terraform `1.7.0` or newer,
which introduced the provider mocks. The module itself keeps the requirement above.

Deployment configuration
----------

The Delivery module has the following inputs available for configuring the deployment and the server itself:

Below you will find a complete configuration example. It places the server in a network of its
own. For an existing network, see
[Placing the server in an existing network](#placing-the-server-in-an-existing-network).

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
  with `gcloud compute instances reset delivery-server --project <project> --zone <zone>`.
  The VM downloads the image only when it boots. It does so on every boot, so removing the role
  later stops the server at the next restart of the VM. The download error is in the output of
  the startup script:
  `gcloud compute instances get-serial-port-output delivery-server --project <project> --zone <zone>`.

In these commands, `<project>` and `<zone>` are the values of the `project` and `zone` inputs of
the module. Always give the project. Without `--project`, `gcloud` uses the project of its own
active configuration, and if that project has a VM with the same name in the same zone,
the command acts on that VM instead.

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

Placing the server in an existing network
----------

By default, the module creates a VPC network of its own for the server, as the example above
shows, and the applications connect to the server over the internet, through the external IP
address given in `vm_address`. The module can instead place the server in an existing subnetwork,
such as a subnetwork of the network that the applications run in. The applications then connect
to the server by its internal IP address, and the server can stay unreachable from the internet.
See [Which applications can use the internal IP address](#which-applications-can-use-the-internal-ip-address).

### What the module does, and what it does not do

When `subnetwork` is given, the module creates only the instance template and the VM, in that
subnetwork. **It creates no VPC network, no subnetwork, and no firewall rules,** and it does not
change the default network tier of the project. The network belongs to you, and so do its
firewall rules and its settings. Before the server can work, you must do the steps in
[What you must do](#what-you-must-do) below.

The VM carries the network tag `grpc`, as in the network of the module. Any firewall rule of your
network that targets this tag applies to the server VM too.

### The inputs

| Input                 | Required                  | What it does                                                                                                                                                                                                                                                     |
|-----------------------|---------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `subnetwork`          | No                        | The name of an existing subnetwork in `region`, such as `apps-europe-west1`, not its self link. When it is omitted, the module creates a network of its own, as in the example above.                                                                           |
| `subnetwork_project`  | No                        | The ID of the project that the subnetwork belongs to, for a subnetwork of a Shared VPC. When it is omitted, the module looks for the subnetwork in `project`. See [Shared VPC](#4-for-a-shared-vpc-give-the-host-project-and-the-role-to-use-its-subnetwork). |
| `vm_internal_address` | No                        | The internal IP address of the VM, in the IP address range of the subnetwork. When it is omitted, Compute Engine picks a free address when it creates the VM, and a new VM can get a different one.                                                            |
| `vm_address`          | Only without `subnetwork` | The static external IP address of the VM. With `subnetwork`, it is optional: without it, the VM has no external IP address and cannot be reached from the internet.                                                                                            |

`vm_address` and `vm_internal_address` can be given together, for example while the applications
move from the external to the internal address.

`terraform plan` fails, with an error that names the problem, when:

- neither `subnetwork` nor `vm_address` is given. In the network of the module, nothing but
  the external IP address lets the applications reach the server;
- `vm_internal_address` or `subnetwork_project` is given without `subnetwork`;
- `subnetwork` is not a name, for example a self link;
- `vm_internal_address` is not an IPv4 address.

### Example

The example places the server in an existing subnetwork named `apps-europe-west1`, which belongs
to a network named `apps`. It reserves the internal IP address of the server, so that no other VM
takes it. The provider configuration, the service account, and the other inputs of the module are
the same as in the example above.

```terraform
resource "google_compute_address" "delivery-internal-ip" {   # The internal IP address of the Delivery server.
  project      = var.project
  region       = var.region
  name         = "delivery-internal-ip"   # Choose the name you'd like.
  address_type = "INTERNAL"
  subnetwork   = "apps-europe-west1"   # The subnetwork given to the module below.
  address      = "10.0.0.10"   # Optional: without it, Compute Engine picks a free address in the subnetwork.
}

module "delivery" {
  # ... The same inputs as in the example above, except `vm_address`.
  subnetwork          = "apps-europe-west1"
  vm_internal_address = google_compute_address.delivery-internal-ip.address
}
```

The applications then connect to `"${module.delivery.internal_ip_address}:${module.delivery.port}"`.

### What you must do

In the `gcloud` commands below, `<project>` and `<zone>` are the values of the `project` and `zone`
inputs of the module. The VM is always in that project, even when its subnetwork is in another one.
Always give the project. Without `--project`, `gcloud` uses the project of its own active
configuration, and the command may act on a VM or a subnetwork with the same name there.

#### 1. Allow the applications to connect

A VPC network blocks every incoming connection that no firewall rule allows. In the network of
the subnetwork, create an ingress firewall rule that:

- **allows TCP to the gRPC port of the server,** the `port` input (`8484` by default), from
  the IP address ranges the applications connect from;
- **targets the server VM.** Google recommends targeting by service account when a rule must
  apply to specific VMs only ([VPC firewall rules][firewall-rules]). The VM runs under the account
  given in `service_account_email`, so a rule that targets this account applies to the server VM
  only, as long as the account is dedicated to the server. A rule that targets the `grpc` tag is
  weaker: any rule in the network that targets `grpc` applies to the VM, and anyone who can edit
  a VM can change its tags.

```terraform
resource "google_compute_firewall" "delivery-grpc" {
  project                 = var.project   # The project of the network. For a Shared VPC, the host project.
  network                 = "apps"   # The network of the subnetwork given in `subnetwork`.
  name                    = "allow-delivery-grpc"   # Choose the name you'd like.
  direction               = "INGRESS"
  source_ranges           = ["10.0.0.0/8"]   # The IP address ranges the applications connect from.
  target_service_accounts = [google_service_account.delivery.email]   # The account the Delivery server VM runs under.
  allow {
    protocol = "tcp"
    ports    = [tostring(module.delivery.port)]   # Follows the `port` input of the module.
  }
}
```

The rule takes the port from the `port` output, so it follows a later change of the `port` input.

When the Admin server is enabled, create a second rule in the same way for the port in the
`admin_port` output, from the addresses of the people who use the Admin web interface. A VM with
no external IP address is reachable only from inside its network: for example through a VPN, or
through IAP TCP forwarding, which is described for SSH below. With IAP, the rule must allow
`35.235.240.0/20`, and the command is
`gcloud compute start-iap-tunnel delivery-server <admin port> --local-host-port=localhost:<admin port> --project <project> --zone <zone>`.

**If the rule is missing,** the server starts and runs, but the connections of the applications
time out. Neither Terraform nor the server reports anything. The `default` network is an exception:
its rule `default-allow-internal` allows connections from `10.128.0.0/9` on all TCP and UDP ports,
unless that rule was removed. To fix it, create the rule. It takes effect without restarting
the VM.

#### 2. Let the VM reach Google APIs

This is needed when `vm_address` is omitted. A VM with no external IP address cannot reach Google
APIs unless its subnetwork has [Private Google Access][private-google-access] turned on. The VM
needs Google APIs to download the server image from Artifact Registry when it boots, and to send
its logs to Cloud Logging. Before you apply the module:

1. **Turn on Private Google Access on the subnetwork** given in `subnetwork`:
   - with `gcloud`:
     `gcloud compute networks subnets update <subnetwork> --project <subnetwork project> --region <region> --enable-private-ip-google-access`.
     Here, `<subnetwork project>` is the project that the subnetwork belongs to. For a Shared VPC,
     it is the host project, the one given in `subnetwork_project`. Otherwise, it is `<project>`;
   - in Terraform: `private_ip_google_access = true` on the `google_compute_subnetwork` resource.

   The published Delivery server image is in Artifact Registry, so for that image this step is
   enough.
2. **Set up [Cloud NAT][cloud-nat] for the subnetwork,** only when the image is in a registry
   outside Google, such as Docker Hub.

The module neither sets these up nor checks them, because they are settings of your network.

**If it is missing,** `terraform apply` succeeds, because Terraform does not wait for the server
to start, but the server never starts: the VM cannot download the image. To find the error:

- **In every case, read the output of the startup script,** which has the error:
  `gcloud compute instances get-serial-port-output delivery-server --project <project> --zone <zone>`.
- **When Private Google Access is off,** do not expect anything in Cloud Logging: the VM cannot
  reach it, so none of its logs arrive there.
- **When Private Google Access is on, and only Cloud NAT is missing** for an image outside Google,
  the VM still reaches Cloud Logging. Look at the logs of the VM there too.

To fix it, turn on Private Google Access, or set up Cloud NAT, and then restart the VM, because
the VM downloads the image only when it boots:
`gcloud compute instances reset delivery-server --project <project> --zone <zone>`.
Turning Private Google Access off later stops the logs from reaching Cloud Logging, and stops
the server at the next restart of the VM.

#### 3. Allow SSH, if you need it

SSH is needed only to look into the VM, for example to read the output of the server with
`sudo docker logs delivery-server`. The server works without it. The network of the module allows
SSH from any IPv4 address, but in your network the module creates no rule for SSH.

To connect to a VM with no external IP address from outside its network, use
[IAP TCP forwarding][iap-tcp]:

1. **Create a firewall rule** that allows TCP port `22` to the server VM from `35.235.240.0/20`,
   the range IAP connects from.
2. **Give the person who connects** the IAP-secured Tunnel User role
   (`roles/iap.tunnelResourceAccessor`), and permission to connect to the VM over SSH, for example
   the Compute Instance Admin role (`roles/compute.instanceAdmin.v1`).
3. **Connect** with
   `gcloud compute ssh delivery-server --project <project> --zone <zone> --tunnel-through-iap`.
   For a VM with no external IP address, `gcloud` uses IAP even without `--tunnel-through-iap`.

IAP works for a VM with an external IP address too, and it is safer than opening port `22` to
the internet.

**If it is missing,** SSH connections time out, and the server keeps working. The output of
the startup script is still available without SSH:
`gcloud compute instances get-serial-port-output delivery-server --project <project> --zone <zone>`.

#### 4. For a Shared VPC: give the host project, and the role to use its subnetwork

In a [Shared VPC][shared-vpc], a network belongs to a *host project*, and *service projects*
create their VMs in its subnetworks. To place the server in such a subnetwork:

- **Give the ID of the host project in `subnetwork_project`.** The instance template and the VM
  stay in `project`, which must be a service project attached to the host project.
- **Give the identity running Terraform the Compute Network User role**
  (`roles/compute.networkUser`) on the subnetwork or on the whole host project.
- **Set up the firewall rules, Private Google Access, and Cloud NAT from steps 1 to 3 in the host
  project,** because they belong to the network and its subnetworks. Usually, whoever administers
  the host project does it. The roles from step 3 are for the VM, so grant them in `project`.

**Only if you want a fixed internal IP address,** reserve it, and pass it in `vm_internal_address`.
Create the `google_compute_address` in `project`, not in the host project, and set its `subnetwork`
to the self link of the shared subnetwork, such as
`projects/HOST_PROJECT/regions/REGION/subnetworks/SUBNETWORK`. When you omit `vm_internal_address`,
Compute Engine picks a free address in the shared subnetwork, and there is nothing to reserve.

**Check the host project before you apply the module,** because Terraform may not report
a missing `subnetwork_project`:

1. Find the ID of the host project that your service project is attached to:
   `gcloud compute shared-vpc get-host-project <project>`.
2. In the output of `terraform plan`, make sure that `subnetwork_project` of the instance template
   and of the VM is that ID.

**If `subnetwork_project` is missing,** the module looks for the subnetwork in `project`, which is
the service project. What happens next depends on whether the service project has a subnetwork
with the same name in the same region:

- **If it has none,** `terraform apply` fails, because the subnetwork is not there.
- **If it has one,** `terraform apply` succeeds, and places the server in that subnetwork instead
  of the shared one. Terraform reports no error, because it cannot know which of the two you meant.
  The server is then in the wrong network, where the applications of the Shared VPC normally cannot
  reach it.

To fix it, give the host project in `subnetwork_project`, and apply again. If the server was placed
in the wrong network, this replaces the instance template and the VM, with a downtime while the new
VM starts.

**If the Compute Network User role is missing,** `terraform apply` fails with a permission error
from Compute Engine when it creates the instance template or the VM.

If something from steps 1 to 3 is missing, Terraform reports no error, in a Shared VPC as in any
other network. Each step says what happens then.

### Removing the external IP address later

Removing `vm_address` from the configuration does not remove the external IP address from a VM
that already has one. For a VM created from an instance template, the Google provider keeps every
setting of an existing VM that the configuration leaves out. The module checks for this case, and
`terraform plan` fails with an error rather than leaving the server reachable from the internet.
To remove the address, replace the VM, which causes a downtime while the new VM starts:

```shell
terraform apply -replace='module.delivery.google_compute_instance_from_template.delivery-server'
```

Here, `delivery` is the name of your module block. If you no longer need the reserved static
external IP address, delete it only after the VM is replaced, because an address in use cannot be
deleted.

### Moving an existing deployment into an existing network

Adding `subnetwork` to the configuration of an existing deployment:

- **destroys the `delivery` network,** its subnetwork, and its firewall rules;
- **replaces the instance template and the VM,** with a downtime while the new VM starts;
- **keeps the default network tier of the project as it is.** Terraform only stops managing it.

If the applications must keep reaching the server by its external IP address while they move to
the internal one, keep `vm_address` during the move. The firewall rules of the network of
the module are destroyed with it, so a rule of your network must then allow the external
addresses of the applications as well.

### Which applications can use the internal IP address

An application can connect to the server by its internal IP address only when its traffic reaches
the VPC network of the server:

| Where the application runs                     | How it reaches the internal IP address                                                                                                                                                                                             |
|------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Compute Engine or GKE, in the same VPC network | Directly.                                                                                                                                                                                                                          |
| App Engine flexible environment                | Directly, when the application runs in the network of the server. Its instances use the `default` network unless `app.yaml` names another one ([network settings][gae-flex-network]).                                            |
| App Engine standard environment                | Through Direct VPC egress, generally available since November 12, 2026 ([release notes][gae-standard-release-notes]), with the limitations listed below. Or through a [Serverless VPC Access connector][serverless-vpc-access]. |
| Cloud Run                                      | Through Direct VPC egress, generally available since April 24, 2024 ([announcement][cloud-run-direct-vpc-egress]). Or through a [Serverless VPC Access connector][serverless-vpc-access].                                      |
| Anywhere else, including outside Google Cloud  | Through a private connection to the network of the server, such as a VPN or Interconnect connection.                                                                                                                              |

An application with none of these ways cannot use the internal IP address. It can connect to
the server only over the internet, by the external IP address. For that, the VM needs `vm_address`,
and a firewall rule of your network must allow the external addresses of the application.
A server with an internal IP address only is out of reach for such an application.

The firewall rule of [step 1](#1-allow-the-applications-to-connect) must allow the addresses that
the traffic comes from: for Direct VPC egress, the IP address range of the subnetwork it uses; for
a connector, the IP address range of the connector.

The limitations of Direct VPC egress for App Engine standard
([documentation][gae-standard-direct-vpc-egress]):

- In some regions, it is available only by invitation, through Google Cloud support. Check
  the region of your App Engine application before relying on it.
- It cannot be turned on for an existing version of a service. You need to deploy a new version.
- By default, up to 100 instances per version can use it.
- The subnetwork it uses must be `/26` or larger.

Outputs
----------

| Output                | Description                                                                                                                                             |
|-----------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------|
| `server`              | The name of the created Delivery server VM.                                                                                                             |
| `ip_address`          | The external IP address of the VM: the one given in `vm_address`. `null` when `vm_address` is omitted.                                                  |
| `internal_ip_address` | The internal IP address of the VM: the one given in `vm_internal_address`, or, when it is omitted, the one Compute Engine picked.                       |
| `port`                | The port on which the Delivery server accepts gRPC connections.                                                                                         |
| `admin_port`          | The port of the Admin server web interface: the `port` of the `admin` input, or `8080` when it is omitted. `null` while the Admin server is disabled. |
| `network`             | The VPC network the module created: its name and the subnetwork of every configured region. `null` when `subnetwork` is given.                          |

`ip_address` and `port` together give the address at which the main application reaches the
server over the internet; `internal_ip_address` and `port`, the address inside the network.
Reading `ip_address` or `internal_ip_address` also makes the reader depend on the VM, so that
the resources configured with the address of the server are created after the server itself:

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

The network that the module creates became optional, with the new `subnetwork` input. As a result,
its address in the Terraform state gained the index `[0]`: `module.delivery_network` became
`module.delivery_network[0]`. The module carries a `moved` block for it, so `terraform plan` lists
the network, its subnetwork, and its firewall rules as moved, with lines such as
`module.delivery.module.delivery_network.<...> has moved to module.delivery.module.delivery_network[0].<...>`,
and creates, changes, or destroys none of them. The other new inputs, `subnetwork_project` and
`vm_internal_address`, are optional too. Without the new inputs, the module creates the same
resources, with the same settings, as before.

The module now names the project of the subnetwork, `project`, in the instance template and in
the VM. Before, the Google provider took that project from the `provider` block. Existing
deployments see no change, because the state already holds the same project. The one exception is
a configuration that gives the project *number* in the `project` input. The state holds the project
ID, so the two differ, and `terraform plan` shows the instance template and the VM as replaced.
The input expects the project ID.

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
[cloud-nat]: https://docs.cloud.google.com/nat/docs/overview
[cloud-run-direct-vpc-egress]: https://cloud.google.com/blog/products/serverless/direct-vpc-egress-for-cloud-run-is-now-ga
[delivery-release]: https://github.com/SpineEventEngine/delivery/releases/tag/v0.24.0
[delivery-repo]: https://github.com/SpineEventEngine/delivery
[e2-machine]: https://cloud.google.com/compute/docs/general-purpose-machines#e2_machine_types_table
[firewall-rules]: https://docs.cloud.google.com/firewall/docs/firewalls
[gae-flex-network]: https://docs.cloud.google.com/appengine/docs/flexible/reference/app-yaml
[gae-standard-direct-vpc-egress]: https://docs.cloud.google.com/appengine/docs/standard/vpc-direct-vpc
[gae-standard-release-notes]: https://docs.cloud.google.com/appengine/docs/standard/go/release-notes
[gce-machine-resource]: https://cloud.google.com/compute/docs/machine-resource
[iap-tcp]: https://docs.cloud.google.com/iap/docs/using-tcp-forwarding
[instance-metadata]: https://cloud.google.com/compute/docs/metadata/overview
[private-google-access]: https://docs.cloud.google.com/vpc/docs/private-google-access
[regions-zones]: https://cloud.google.com/compute/docs/regions-zones
[server-readme]: https://github.com/SpineEventEngine/delivery/blob/master/server/README.md
[serverless-vpc-access]: https://docs.cloud.google.com/vpc/docs/serverless-vpc-access
[shared-vpc]: https://docs.cloud.google.com/vpc/docs/shared-vpc
[tfvars]: https://developer.hashicorp.com/terraform/tutorials/configuration-language/sensitive-variables#set-values-with-a-tfvars-file
[vm-instance-template]: https://registry.terraform.io/modules/terraform-google-modules/vm/google/latest/submodules/instance_template
[vm-issue-602]: https://github.com/terraform-google-modules/terraform-google-vm/issues/602
