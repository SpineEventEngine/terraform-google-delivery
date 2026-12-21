Delivery VPC
-----------

This module is responsible for preparing a VPC network and subnetworks for the provided
list of GCP regions.

The Delivery module in the root of this repository calls this module only when its `subnetwork`
input is omitted. With `subnetwork`, the server is placed in an existing network, and this module
creates nothing.

The created VPC is pre-configured with SSH and gRPC firewall rules. The gRPC rule opens
`var.grpc_port` on the instances tagged `grpc`.
