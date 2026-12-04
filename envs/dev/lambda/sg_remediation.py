"""Revoke security group ingress rules that are open to the whole internet.

Triggered by EventBridge on AuthorizeSecurityGroupIngress / ModifySecurityGroupRules
(CloudTrail management events). For the security group named in the event it:
  1. skips groups outside the protected VPCs or tagged as public by design,
  2. finds ingress rules open to 0.0.0.0/0 or ::/0,
  3. revokes them (unless DRY_RUN=true),
  4. sends an SNS notification.
"""
import logging
import os

import boto3
from botocore.exceptions import ClientError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

ec2 = boto3.client("ec2")
sns = boto3.client("sns")

SNS_TOPIC_ARN = os.environ["SNS_TOPIC_ARN"]
PROTECTED_VPC_IDS = {v for v in os.environ.get("PROTECTED_VPC_IDS", "").split(",") if v}
EXEMPT_TAG_KEY = os.environ.get("EXEMPT_TAG_KEY", "AllowPublicIngress")
DRY_RUN = os.environ.get("DRY_RUN", "false").lower() == "true"


def _find_group_id(obj):
    """Find the target security group id in CloudTrail requestParameters.

    The key is 'groupId' for AuthorizeSecurityGroupIngress and is nested under
    'ModifySecurityGroupRulesRequest' -> 'GroupId' for ModifySecurityGroupRules,
    so search case-insensitively and check the current level before going deeper.
    """
    if isinstance(obj, dict):
        for key, value in obj.items():
            if key.lower() == "groupid" and isinstance(value, str):
                return value
        for value in obj.values():
            found = _find_group_id(value)
            if found:
                return found
    elif isinstance(obj, list):
        for item in obj:
            found = _find_group_id(item)
            if found:
                return found
    return None


def _open_ingress_rules(group_id):
    rules = []
    paginator = ec2.get_paginator("describe_security_group_rules")
    for page in paginator.paginate(Filters=[{"Name": "group-id", "Values": [group_id]}]):
        for rule in page["SecurityGroupRules"]:
            if rule["IsEgress"]:
                continue
            if rule.get("CidrIpv4") == "0.0.0.0/0" or rule.get("CidrIpv6") == "::/0":
                rules.append(rule)
    return rules


def _format_rule(rule):
    if rule["IpProtocol"] == "-1":
        what = "all traffic"
    else:
        what = f"{rule['IpProtocol']} {rule['FromPort']}-{rule['ToPort']}"
    source = rule.get("CidrIpv4") or rule.get("CidrIpv6")
    return f"{rule['SecurityGroupRuleId']}: {what} from {source}"


def _notify(subject, lines):
    sns.publish(TopicArn=SNS_TOPIC_ARN, Subject=subject[:100], Message="\n".join(lines))


def lambda_handler(event, context):
    detail = event.get("detail") or {}
    event_name = detail.get("eventName", "unknown")
    actor = (detail.get("userIdentity") or {}).get("arn", "unknown")

    group_id = _find_group_id(detail.get("requestParameters"))
    if not group_id:
        logger.warning("No security group id found in event %s", event_name)
        return {"status": "ignored", "reason": "no group id"}

    try:
        group = ec2.describe_security_groups(GroupIds=[group_id])["SecurityGroups"][0]
    except ClientError as err:
        if err.response["Error"]["Code"] == "InvalidGroup.NotFound":
            logger.info("%s no longer exists", group_id)
            return {"status": "ignored", "reason": "group gone"}
        raise

    if PROTECTED_VPC_IDS and group["VpcId"] not in PROTECTED_VPC_IDS:
        logger.info("%s is in %s, outside the protected VPCs", group_id, group["VpcId"])
        return {"status": "ignored", "reason": "out of scope"}

    tags = {t["Key"]: t["Value"] for t in group.get("Tags", [])}
    if tags.get(EXEMPT_TAG_KEY, "").lower() == "true":
        logger.info("%s is tagged %s=true, skipping", group_id, EXEMPT_TAG_KEY)
        return {"status": "ignored", "reason": "exempt"}

    offending = _open_ingress_rules(group_id)
    if not offending:
        logger.info("%s has no rule open to the internet", group_id)
        return {"status": "clean"}

    described = [_format_rule(r) for r in offending]
    header = [
        f"Security group: {group_id} ({group.get('GroupName')})",
        f"VPC: {group['VpcId']}",
        f"Changed by: {actor}",
        f"API call: {event_name}",
        "Rules open to the internet:",
        *[f"  - {d}" for d in described],
    ]

    if DRY_RUN:
        logger.info("DRY RUN, would revoke: %s", described)
        _notify(f"[DRY RUN] Open security group found: {group_id}", header)
        return {"status": "dry-run", "rules": described}

    try:
        ec2.revoke_security_group_ingress(
            GroupId=group_id,
            SecurityGroupRuleIds=[r["SecurityGroupRuleId"] for r in offending],
        )
    except ClientError:
        logger.exception("Failed to revoke rules on %s", group_id)
        _notify(f"FAILED to remediate open security group: {group_id}", header)
        raise

    logger.info("Revoked on %s: %s", group_id, described)
    _notify(f"Security group remediated: {group_id}", header + ["", "The rules above were revoked automatically."])
    return {"status": "remediated", "rules": described}
