#!/usr/bin/env bash
# Delete every object version and delete marker of a bucket (used by `terraform destroy`:
# CloudFormation refuses to delete a non-empty versioned bucket).
set -euo pipefail
B=$1
aws s3api head-bucket --bucket "$B" >/dev/null 2>&1 || exit 0
while :; do
  json=$(aws s3api list-object-versions --bucket "$B" --max-items 500 --output json \
    --query '{Objects: [Versions, DeleteMarkers][][].{Key: Key, VersionId: VersionId}}')
  [ "$(echo "$json" | jq '.Objects | length')" = "0" ] && break
  aws s3api delete-objects --bucket "$B" --delete "$(echo "$json" | jq -c '. + {Quiet: true}')" >/dev/null
done
echo "emptied s3://$B"
