# Tears down the console-built products-api DEV service (pre-Terraform).
# Keeps: budget, apigw-account-cloudwatch-role, API Gateway account setting, state bucket.
param([string]$ApiId = "hhztkkywrf")

$env:AWS_PROFILE = "lab"
$env:AWS_REGION  = "ap-southeast-2"
$fn    = "products-api-dev-fn"
$role  = "products-api-dev-role"
$table = "products-api-dev-products"

$answer = Read-Host "Delete products-api DEV console resources (API $ApiId) in ap-southeast-2? Type 'delete dev'"
if ($answer -ne "delete dev") { Write-Host "Aborted."; exit 1 }

function Step([string]$Description, [scriptblock]$Command) {
    Write-Host "-> $Description" -ForegroundColor Cyan
    & $Command 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-Warning "   not found or failed (continuing)" }
}

# 1. API first: stops traffic and stops API Gateway from recreating its log group
Step "Delete REST API $ApiId"      { aws apigateway delete-rest-api --rest-api-id $ApiId }

# 2. Lambda (its invoke permission and env vars go with it)
Step "Delete Lambda $fn"           { aws lambda delete-function --function-name $fn }

# 3. DynamoDB (test data is lost)
Step "Delete table $table"         { aws dynamodb delete-table --table-name $table }
Step "Wait for table deletion"     { aws dynamodb wait table-not-exists --table-name $table }

# 4. SSM parameters
Step "Delete SSM parameters"       { aws ssm delete-parameters --names /products-api/dev/Products/MaxPageSize /products-api/dev/Admin/ApiKey }

# 5. IAM role: inline + attached policies first, then the role
$inline = (aws iam list-role-policies --role-name $role --query "PolicyNames" --output text) -split "\s+" | Where-Object { $_ -and $_ -ne "None" }
foreach ($p in $inline) { Step "Delete inline policy $p" { aws iam delete-role-policy --role-name $role --policy-name $p } }
$attached = (aws iam list-attached-role-policies --role-name $role --query "AttachedPolicies[].PolicyArn" --output text) -split "\s+" | Where-Object { $_ -and $_ -ne "None" }
foreach ($a in $attached) { Step "Detach $a" { aws iam detach-role-policy --role-name $role --policy-arn $a } }
Step "Delete role $role"           { aws iam delete-role --role-name $role }

# 6. Log groups last
foreach ($lg in @("/aws/lambda/$fn", "/aws/apigateway/products-api-dev-access", "API-Gateway-Execution-Logs_$ApiId/dev")) {
    Step "Delete log group $lg"    { aws logs delete-log-group --log-group-name $lg }
}

# 7. Verify: every line below must be empty
Write-Host "`n=== Must be EMPTY ===" -ForegroundColor Yellow
aws apigateway get-rest-apis --query "items[?name=='products-api-dev-api'].id" --output text
aws lambda list-functions --query "Functions[?starts_with(FunctionName,'products-api')].FunctionName" --output text
aws dynamodb list-tables --query "TableNames[?starts_with(@,'products-api')]" --output text
aws ssm get-parameters-by-path --path /products-api/ --recursive --query "Parameters[].Name" --output text
aws iam list-roles --query "Roles[?starts_with(RoleName,'products-api')].RoleName" --output text
aws logs describe-log-groups --log-group-name-prefix /aws/lambda/products-api --query "logGroups[].logGroupName" --output text
aws logs describe-log-groups --log-group-name-prefix /aws/apigateway/products-api --query "logGroups[].logGroupName" --output text
aws logs describe-log-groups --log-group-name-prefix API-Gateway-Execution-Logs_ --query "logGroups[].logGroupName" --output text

Write-Host "`n=== Must STILL EXIST ===" -ForegroundColor Green
aws budgets describe-budgets --account-id 283391396849 --query "Budgets[].BudgetName" --output text
aws iam get-role --role-name apigw-account-cloudwatch-role --query Role.Arn --output text
aws apigateway get-account --query cloudwatchRoleArn --output text