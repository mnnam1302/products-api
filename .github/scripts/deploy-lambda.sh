#!/usr/bin/env bash
# Deploys a Lambda zip as a new immutable version, moves the "live" alias,
# smoke-tests /health, and rolls the alias back if the smoke test fails.
# Required env vars: FUNCTION_NAME, INVOKE_URL, ZIP_PATH
set -euo pipefail

: "${FUNCTION_NAME:?FUNCTION_NAME is required}"
: "${INVOKE_URL:?INVOKE_URL is required}"
: "${ZIP_PATH:?ZIP_PATH is required}"

ALIAS="live"
RUN_ID="${GITHUB_RUN_ID:-local}"
COMMIT="${GITHUB_SHA:-local}"

# 1. Remember what is live now (rollback target)
prev=$(aws lambda get-alias --function-name "$FUNCTION_NAME" --name "$ALIAS" \
  --query FunctionVersion --output text)
echo "Previous live version: $prev"

# 2. Upload the code and publish a new immutable version
new=$(aws lambda update-function-code --function-name "$FUNCTION_NAME" \
  --zip-file "fileb://$ZIP_PATH" --publish --query Version --output text)
echo "Published version: $new"
aws lambda wait published-version-active --function-name "$FUNCTION_NAME" --qualifier "$new"

# 3. Release: move the alias (description records which commit is live)
aws lambda update-alias --function-name "$FUNCTION_NAME" --name "$ALIAS" \
  --function-version "$new" --description "run $RUN_ID commit $COMMIT" > /dev/null
echo "Alias $ALIAS -> $new"

# 4. Smoke test (retries cover the first cold start)
for attempt in 1 2 3 4 5; do
  code=$(curl -s -o /dev/null -w '%{http_code}' "$INVOKE_URL/health" || true)
  echo "Smoke test attempt $attempt: HTTP $code"
  if [ "$code" = "200" ]; then
    {
      echo "### $FUNCTION_NAME"
      echo "| previous | new | commit |"
      echo "|---|---|---|"
      echo "| $prev | **$new** | \`$COMMIT\` |"
    } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    echo "Deploy OK: $ALIAS=$new (previous $prev)"
    exit 0
  fi
  sleep 5
done

# 5. Automatic rollback
echo "::error::Smoke test failed. Rolling back $ALIAS -> $prev"
aws lambda update-alias --function-name "$FUNCTION_NAME" --name "$ALIAS" \
  --function-version "$prev" --description "rollback by run $RUN_ID" > /dev/null
echo "Rolled back: $ALIAS=$prev"
exit 1