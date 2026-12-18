Delivery Server Instance Template
------

This is a Terraform module that allows to create a GCE Instance template from the
specified image family and container. For more details see [variables](variables.tf),
[outputs](outputs.tf) and the [entrypoint](main.tf) of this module.

The module is internal: the Delivery module in the root of this repository calls it, and
the callers of the Delivery module do not set its inputs themselves.

Service account
------

The instances run under the service account whose email is given in `service_account_email`.
The Delivery module passes its own `service_account_email` input here unchanged. This module
creates no service account and grants no IAM roles: it builds the template with the
Google-maintained [`instance_template`][upstream] module, and passes it the account as follows:

```terraform
create_service_account = false   # The upstream module would otherwise create an account.
service_account = {
  email  = var.service_account_email
  scopes = ["https://www.googleapis.com/auth/cloud-platform"]
}
```

The `cloud-platform` scope leaves the access of the instances to the IAM roles of the account.

[upstream]: https://registry.terraform.io/modules/terraform-google-modules/vm/google/latest/submodules/instance_template
