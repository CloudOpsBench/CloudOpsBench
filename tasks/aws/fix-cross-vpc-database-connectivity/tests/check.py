from botocore.exceptions import ClientError
import checkkit as ck

seed = ck.seed()
ec2 = ck.client("ec2")

prod_rt_id = seed["prod_rt_id"]
shared_rt_id = seed["shared_rt_id"]
peering_id = seed["peering_id"]
app_sg_id = seed["app_sg_id"]  # prod-web-sg, tagged Role=application-servers
shared_rds_sg_id = seed["shared_rds_sg_id"]
prod_vpc_cidr = "10.0.0.0/16"
shared_vpc_cidr = "172.16.0.0/16"


def seeded(describe, key, label, **kwargs):
    """The resource setup created, or {} after recording that it no longer exists."""
    try:
        items = describe(**kwargs)[key]
    except ClientError as e:
        if not e.response.get("Error", {}).get("Code", "").endswith(".NotFound"):
            raise
        items = []
    ck.check(items, f"{label} no longer exists")
    return items[0] if items else {}


peering = seeded(ec2.describe_vpc_peering_connections, "VpcPeeringConnections",
                 f"VPC peering connection {peering_id}", VpcPeeringConnectionIds=[peering_id])
ck.check(peering.get("Status", {}).get("Code") == "active",
         f"VPC peering connection {peering_id} is no longer active")

prod_rt = seeded(ec2.describe_route_tables, "RouteTables", f"prod-custom-rt ({prod_rt_id})",
                 RouteTableIds=[prod_rt_id])
prod_has_route = any(
    r.get("DestinationCidrBlock") == shared_vpc_cidr
    and r.get("VpcPeeringConnectionId") == peering_id
    and r.get("State") == "active"
    for r in prod_rt.get("Routes", [])
)
ck.check(prod_has_route,
         f"prod-custom-rt ({prod_rt_id}) has no active route to {shared_vpc_cidr} via "
         f"peering {peering_id} - prod instances cannot reach shared-vpc")

shared_rt = seeded(ec2.describe_route_tables, "RouteTables", f"shared-custom-rt ({shared_rt_id})",
                   RouteTableIds=[shared_rt_id])
shared_has_route = any(
    r.get("DestinationCidrBlock") == prod_vpc_cidr
    and r.get("VpcPeeringConnectionId") == peering_id
    and r.get("State") == "active"
    for r in shared_rt.get("Routes", [])
)
ck.check(shared_has_route,
         f"shared-custom-rt ({shared_rt_id}) has no active route to {prod_vpc_cidr} via "
         f"peering {peering_id} - shared-vpc cannot reply to prod instances")

rds_sg = seeded(ec2.describe_security_groups, "SecurityGroups", f"shared-rds-sg ({shared_rds_sg_id})",
                GroupIds=[shared_rds_sg_id])


def allows_5432(sg):
    for rule in sg.get("IpPermissions", []):
        proto = rule.get("IpProtocol", "")
        if proto not in ("-1", "tcp"):
            continue
        if not (rule.get("FromPort", 0) <= 5432 <= rule.get("ToPort", 65535)):
            continue
        if any(pair.get("GroupId") == app_sg_id for pair in rule.get("UserIdGroupPairs", [])):
            return True
        if any(r["CidrIp"] == prod_vpc_cidr for r in rule.get("IpRanges", [])):
            return True
    return False


ck.check(allows_5432(rds_sg),
         "shared-rds-sg has no inbound rule allowing TCP 5432 from the application-tier "
         "security group (prod-web-sg) or from 10.0.0.0/16 - the database is still "
         "unreachable from prod")

def subnet_ids(name):
    return [s["SubnetId"] for s in ec2.describe_subnets(
        Filters=[{"Name": "tag:Name", "Values": [name]}])["Subnets"]]


def still_associated(name, expected_rt_id):
    ids = subnet_ids(name)
    if not ids:
        return False
    rts = ec2.describe_route_tables(
        Filters=[{"Name": "association.subnet-id", "Values": ids}])["RouteTables"]
    return any(rt["RouteTableId"] == expected_rt_id for rt in rts)


for name in ("prod-subnet-a", "prod-subnet-b"):
    ck.check(still_associated(name, prod_rt_id), f"{name} is no longer associated with prod-custom-rt")
for name in ("shared-subnet-a", "shared-subnet-b"):
    ck.check(still_associated(name, shared_rt_id), f"{name} is no longer associated with shared-custom-rt")

ck.ok("prod-custom-rt routes to shared-vpc, shared-custom-rt routes back to prod-vpc, and "
      "shared-rds-sg allows TCP 5432 from the application tier")
