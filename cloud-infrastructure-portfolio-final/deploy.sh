#!/usr/bin/env bash

# Stop on errors, unset variables, or failed commands in pipelines.
set -euo pipefail


# Resolve paths from the script location so it can run from any directory.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="$ROOT_DIR/terraform"
ANSIBLE_DIR="$ROOT_DIR/ansible"
SSH_KEY="$HOME/.ssh/cosc2759-a2"
INVENTORY="$ANSIBLE_DIR/inventory.ini"

echo "=============================================="
echo " COSC2759 Assignment 2 - Section D 8(b) Deployment"
echo "=============================================="


# Fail early if a deployment dependency is missing.
: "${DB_PASSWORD:?Set DB_PASSWORD}"
: "${TF_STATE_BUCKET:?Set TF_STATE_BUCKET}"
export DB_PASSWORD
echo "Checking required tools..."

for command in terraform ansible-playbook aws curl ssh ssh-keygen jq python3; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Error: $command is not installed."
        exit 1
    fi
done

echo "Required tools are available."


# Verify that the current AWS credentials are usable before provisioning.
echo "Checking AWS credentials..."

if ! aws sts get-caller-identity >/dev/null; then
    echo "Error: AWS credentials are invalid or expired."
    exit 1
fi

echo "AWS credentials are valid."


# Reuse an existing SSH key or create one with secure file permissions.
echo "Checking SSH key..."

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

if [ ! -f "$SSH_KEY" ]; then
    echo "Creating SSH key..."

    ssh-keygen -t ed25519 \
        -f "$SSH_KEY" \
        -N ""
fi

chmod 600 "$SSH_KEY"

if [ ! -f "$SSH_KEY.pub" ]; then
    ssh-keygen -y -f "$SSH_KEY" > "$SSH_KEY.pub"
fi

chmod 644 "$SSH_KEY.pub"

echo "SSH key is ready."


# Allow SSH only from the deployment runner's IPv4 address (/32).
echo "Configuring SSH access..."

if [ -z "${TF_VAR_ssh_allowed_cidr:-}" ]; then
    MY_PUBLIC_IP=$(curl -4 -fsS \
        https://checkip.amazonaws.com | tr -d '\r\n')

    export TF_VAR_ssh_allowed_cidr="${MY_PUBLIC_IP}/32"
fi


# Reject malformed CIDRs and network ranges broader than a single host.
python3 - "$TF_VAR_ssh_allowed_cidr" <<'PY'
import ipaddress
import sys

try:
    network = ipaddress.ip_network(sys.argv[1], strict=True)

    if not isinstance(network, ipaddress.IPv4Network):
        raise ValueError("An IPv4 address is required")

    if network.prefixlen != 32:
        raise ValueError("SSH must be restricted to a /32 address")

except ValueError as error:
    print(f"Error: Invalid SSH CIDR: {error}")
    sys.exit(1)
PY

echo "SSH access allowed from: $TF_VAR_ssh_allowed_cidr"


# Provision the infrastructure defined in Terraform.
echo "Initializing Terraform..."

terraform -chdir="$TERRAFORM_DIR" init -input=false -backend-config="bucket=${TF_STATE_BUCKET:?Set TF_STATE_BUCKET}"


echo "Validating Terraform..."

terraform -chdir="$TERRAFORM_DIR" validate


echo "Applying Section D 8(b) AWS infrastructure..."

terraform -chdir="$TERRAFORM_DIR" apply \
    -input=false \
    -auto-approve

echo "Terraform infrastructure created."


# Read dynamic IP addresses instead of hardcoding EC2 endpoints.
echo "Retrieving EC2 IP addresses..."

PUBLIC_IPS=$(terraform -chdir="$TERRAFORM_DIR" output -json public_ips)
PRIVATE_IPS=$(terraform -chdir="$TERRAFORM_DIR" output -json private_ips)

DATABASE_PUBLIC_IP=$(echo "$PUBLIC_IPS" | jq -er '.database')
mapfile -t BACKEND_PUBLIC_IPS < <(echo "$PUBLIC_IPS" | jq -er '.backend[]')
mapfile -t FRONTEND_PUBLIC_IPS < <(echo "$PUBLIC_IPS" | jq -er '.frontend[]')

DATABASE_PRIVATE_IP=$(echo "$PRIVATE_IPS" | jq -er '.database')
mapfile -t BACKEND_PRIVATE_IPS < <(echo "$PRIVATE_IPS" | jq -er '.backend[]')
mapfile -t FRONTEND_PRIVATE_IPS < <(echo "$PRIVATE_IPS" | jq -er '.frontend[]')

if [ "${#BACKEND_PUBLIC_IPS[@]}" -ne 2 ] ||
   [ "${#BACKEND_PRIVATE_IPS[@]}" -ne 2 ]; then
    echo "Error: Expected exactly two Backend EC2 instances."
    exit 1
fi

if [ "${#FRONTEND_PUBLIC_IPS[@]}" -ne 2 ] ||
   [ "${#FRONTEND_PRIVATE_IPS[@]}" -ne 2 ]; then
    echo "Error: Expected exactly two Frontend EC2 instances."
    exit 1
fi

BACKEND_ALB_DNS=$(terraform -chdir="$TERRAFORM_DIR" output -raw backend_alb_dns_name)
BACKEND_TARGET_GROUP_ARN=$(terraform -chdir="$TERRAFORM_DIR" output -raw backend_target_group_arn)
FRONTEND_ALB_DNS=$(terraform -chdir="$TERRAFORM_DIR" output -raw frontend_alb_dns_name)
FRONTEND_TARGET_GROUP_ARN=$(terraform -chdir="$TERRAFORM_DIR" output -raw frontend_target_group_arn)

echo "Database EC2 provisioned."
echo "Two Backend EC2 instances provisioned."
echo "Two Frontend EC2 instances provisioned."


# Use each instance's public address for SSH and its private address for services.
echo "Generating Ansible inventory..."

cat > "$INVENTORY" <<EOF
[database]
$DATABASE_PUBLIC_IP ansible_user=ubuntu ansible_ssh_private_key_file=$SSH_KEY private_ip=$DATABASE_PRIVATE_IP

[backend]
EOF

for index in "${!BACKEND_PUBLIC_IPS[@]}"; do
    printf '%s ansible_user=ubuntu ansible_ssh_private_key_file=%s private_ip=%s\n' \
        "${BACKEND_PUBLIC_IPS[$index]}" \
        "$SSH_KEY" \
        "${BACKEND_PRIVATE_IPS[$index]}" \
        >> "$INVENTORY"
done

printf '\n[frontend]\n' >> "$INVENTORY"
for index in "${!FRONTEND_PUBLIC_IPS[@]}"; do
    printf '%s ansible_user=ubuntu ansible_ssh_private_key_file=%s private_ip=%s\n' \
        "${FRONTEND_PUBLIC_IPS[$index]}" \
        "$SSH_KEY" \
        "${FRONTEND_PRIVATE_IPS[$index]}" \
        >> "$INVENTORY"
done
printf '\n[all:vars]\nansible_python_interpreter=/usr/bin/python3\nbackend_alb_dns_name=%s\n' \
    "$BACKEND_ALB_DNS" >> "$INVENTORY"

echo "Ansible inventory generated."


# EC2 can take time to boot; retry SSH before running Ansible.
echo "Waiting for EC2 SSH access..."

wait_for_ssh() {
    local name="$1"
    local ip="$2"

    for attempt in {1..40}; do
        if ssh \
            -i "$SSH_KEY" \
            -o BatchMode=yes \
            -o ConnectTimeout=5 \
            -o StrictHostKeyChecking=accept-new \
            "ubuntu@$ip" \
            "echo ready" >/dev/null 2>&1; then

            echo "$name EC2 is ready."
            return 0
        fi

        echo "$name EC2 is not ready yet. Retrying..."
        sleep 10
    done

    echo "Error: Could not connect to $name EC2."
    return 1
}

wait_for_ssh "Database" "$DATABASE_PUBLIC_IP"
for index in "${!BACKEND_PUBLIC_IPS[@]}"; do
    wait_for_ssh "Backend $((index + 1))" "${BACKEND_PUBLIC_IPS[$index]}"
done
for index in "${!FRONTEND_PUBLIC_IPS[@]}"; do
    wait_for_ssh "Frontend $((index + 1))" "${FRONTEND_PUBLIC_IPS[$index]}"
done


# Configure the EC2 hosts and start the Docker containers.
echo "Running Ansible deployment..."

ansible-playbook \
    -i "$INVENTORY" \
    "$ANSIBLE_DIR/deploy.yml"

echo "Ansible deployment completed."


# The Backend ALB is private and the Frontend is reachable through its public ALB.
BACKEND_STATUS_URL="http://$BACKEND_ALB_DNS:8080/status"
FRONTEND_STATUS_URL="http://$FRONTEND_ALB_DNS:8081/status"

# Wait until both registered Backend instances pass the private ALB health check.
echo "Waiting for both Backend targets to become healthy..."

BACKEND_TARGETS_READY=false
for attempt in {1..24}; do
    HEALTHY_TARGETS=$(aws elbv2 describe-target-health \
        --target-group-arn "$BACKEND_TARGET_GROUP_ARN" \
        --output json |
        jq '[.TargetHealthDescriptions[]? | select(.TargetHealth.State == "healthy")] | length')

    if [ "$HEALTHY_TARGETS" -eq 2 ]; then
        BACKEND_TARGETS_READY=true
        break
    fi

    echo "Healthy Backend targets: $HEALTHY_TARGETS/2. Retrying..."
    sleep 10
done

if [ "$BACKEND_TARGETS_READY" != true ]; then
    echo "Error: Both Backend targets did not become healthy."
    exit 1
fi

echo "Both Backend targets are healthy."

# Check Backend and Database through the private ALB from a Frontend instance.
echo "Checking Backend and Database through the private ALB..."

BACKEND_READY=false
for attempt in {1..12}; do
    RESPONSE=$(
        ssh \
            -i "$SSH_KEY" \
            -o BatchMode=yes \
            -o ConnectTimeout=5 \
            -o StrictHostKeyChecking=accept-new \
            "ubuntu@${FRONTEND_PUBLIC_IPS[0]}" \
            "python3 -c 'import urllib.request; print(urllib.request.urlopen(\"$BACKEND_STATUS_URL\", timeout=10).read().decode())'" \
            2>/dev/null
    ) || RESPONSE=""

    if printf '%s\n' "$RESPONSE" |
        jq -e '.status == "OK" and .db == "OK"' \
        >/dev/null 2>&1; then
        BACKEND_READY=true
        break
    fi

    echo "Backend and Database are not ready through the ALB yet. Retrying..."
    sleep 5
done

if [ "$BACKEND_READY" != true ]; then
    echo "Error: Backend or Database health check through the ALB failed."
    exit 1
fi

echo "Backend and Database are healthy through the ALB."

# Wait until both registered Frontend instances pass the ALB health check.
echo "Waiting for both Frontend targets to become healthy..."

FRONTEND_TARGETS_READY=false
for attempt in {1..24}; do
    HEALTHY_TARGETS=$(aws elbv2 describe-target-health \
        --target-group-arn "$FRONTEND_TARGET_GROUP_ARN" \
        --output json |
        jq '[.TargetHealthDescriptions[]? | select(.TargetHealth.State == "healthy")] | length')

    if [ "$HEALTHY_TARGETS" -eq 2 ]; then
        FRONTEND_TARGETS_READY=true
        break
    fi

    echo "Healthy Frontend targets: $HEALTHY_TARGETS/2. Retrying..."
    sleep 10
done

if [ "$FRONTEND_TARGETS_READY" != true ]; then
    echo "Error: Both Frontend targets did not become healthy."
    exit 1
fi

echo "Both Frontend targets are healthy."

# Confirm the frontend responds successfully through the public load balancer.
echo "Checking Frontend status..."

FRONTEND_READY=false

for attempt in {1..12}; do

    RESPONSE=$(curl -4 -fsS \
        --connect-timeout 5 \
        --max-time 10 \
        "$FRONTEND_STATUS_URL" 2>/dev/null) || RESPONSE=""

    if printf '%s\n' "$RESPONSE" |
        jq -e '.status == "OK" and .service == "frontend"' \
        >/dev/null 2>&1; then

        FRONTEND_READY=true
        break
    fi

    echo "Frontend is not ready yet. Retrying..."
    sleep 5
done

if [ "$FRONTEND_READY" != true ]; then
    echo "Error: Frontend health check failed."
    exit 1
fi

echo "Frontend is healthy."


# Exercise the application route that calls the Backend through its ALB.
echo "Checking the Posts page through the Frontend and Backend load balancers..."

FRONTEND_POSTS_READY=false
for attempt in {1..12}; do
    if curl -4 -fsS \
        --connect-timeout 5 \
        --max-time 10 \
        "http://$FRONTEND_ALB_DNS:8081/posts" \
        >/dev/null 2>&1; then
        FRONTEND_POSTS_READY=true
        break
    fi

    echo "Posts page is not ready yet. Retrying..."
    sleep 5
done

if [ "$FRONTEND_POSTS_READY" != true ]; then
    echo "Error: Posts page could not reach the Backend through the ALBs."
    exit 1
fi

echo "Posts page is healthy through both ALBs."

# Print connection details only after all required health checks pass.
echo ""
echo "=============================================="
echo " Section D 8(b) Deployment Successful"
echo "=============================================="

echo ""
echo "Three services deployed across five EC2 instances."
echo ""
echo "Database private IP: $DATABASE_PRIVATE_IP"
echo "Backend private IPs: ${BACKEND_PRIVATE_IPS[*]}"
echo "Frontend public IPs: ${FRONTEND_PUBLIC_IPS[*]}"
echo ""
echo "Backend private load balancer URL: $BACKEND_STATUS_URL"
echo "Frontend load balancer URL: http://$FRONTEND_ALB_DNS:8081"
echo ""
echo "Backend targets and Database are healthy."
echo "Frontend is healthy."
echo "All services are healthy."
