# =================================================
# Hetzner Cloud Firewalls for the hcloud nodes
# =================================================

# Cloud firewalls only filter the public interfaces (IPv4 and IPv6); the
# private network, the vSwitch to the hrobot nodes and the load balancer's
# private-IP targets stay untouched, so all cluster-internal traffic
# (k3s API, kubelet, flannel, NodePorts behind the LB, ...) keeps working.
# They are stateful: replies to outbound connections are always allowed.
# Without them, every node exposes e.g. node-exporter (9100), the kubelet
# (10250) and the Traefik NodePorts on its public IPs.
#
# hrobot nodes are not covered: cloud firewalls can't be attached to
# dedicated servers (they need the Robot firewall).

locals {
  # every hcloud node, created or existing, by name -> server id
  hcloud_node_ids = {
    for k, f in merge(local.master_facts, local.agent_facts) :
    k => tonumber(f.provider_id) if var.cluster_nodes[k].type == "hcloud"
  }

  any_ip = ["0.0.0.0/0", "::/0"]
}

# SSH and ICMP (ping, path MTU discovery) on every hcloud node
resource "hcloud_firewall" "nodes" {
  name = "${var.project_name}-nodes"

  rule {
    description = "SSH"
    direction   = "in"
    protocol    = "tcp"
    port        = "22"
    source_ips  = local.any_ip
  }

  rule {
    description = "ICMP"
    direction   = "in"
    protocol    = "icmp"
    source_ips  = local.any_ip
  }
}

resource "hcloud_firewall_attachment" "nodes" {
  firewall_id = hcloud_firewall.nodes.id
  server_ids  = values(local.hcloud_node_ids)
}

# HTTP/HTTPS on the nodes where Traefik listens via hostPort; HTTP is
# needed for Let's Encrypt's HTTP-01 challenges as well. IPv4 only: the
# hostPorts of the IPv4-only cluster aren't mapped for IPv6 (see README)
resource "hcloud_firewall" "ingress" {
  name = "${var.project_name}-ingress"

  rule {
    description = "HTTP"
    direction   = "in"
    protocol    = "tcp"
    port        = "80"
    source_ips  = ["0.0.0.0/0"]
  }

  rule {
    description = "HTTPS"
    direction   = "in"
    protocol    = "tcp"
    port        = "443"
    source_ips  = ["0.0.0.0/0"]
  }
}

locals {
  hcloud_ingress_node_ids = [
    for k, id in local.hcloud_node_ids : id
    if var.cluster_nodes[k].ingress_target
  ]
}

# an attachment needs at least one server
resource "hcloud_firewall_attachment" "ingress" {
  count       = length(local.hcloud_ingress_node_ids) > 0 ? 1 : 0
  firewall_id = hcloud_firewall.ingress.id
  server_ids  = local.hcloud_ingress_node_ids
}
