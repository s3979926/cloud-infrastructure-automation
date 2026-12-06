# Cloud Infrastructure Automation


## Security Improvements

Database passwords previously embedded in configuration and source files are now supplied through environment variables. Local configuration uses an untracked `.env` file, with `.env.example` provided as a template. GitHub Actions uses repository secrets for database credentials, AWS credentials and the SSH private key. This reduces the risk of committing sensitive values to source control.

## Configuration for this edition

- Copy `.env.example` to `.env` and set a unique database password before running `docker compose up --build`. For local Node development, set `DB_PASSWORD`, `DB_USER=foo-user` and `DB_HOST=localhost` in the backend environment.
- For AWS deployment, export `DB_PASSWORD` and `TF_STATE_BUCKET` (an existing S3 bucket in your own account, in us-east-1). Use your own AWS credentials. Initialize Terraform with `terraform -chdir=terraform init -backend-config="bucket=$TF_STATE_BUCKET"`.
- GitHub Actions is manual only. Configure repository variable `TF_STATE_BUCKET` and secrets `DB_PASSWORD`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` (for temporary credentials), and `EC2_SSH_PRIVATE_KEY`. Choose plan first. Deployment and destruction affect real AWS resources and may incur charges.
- Cloud deployment still references the existing external Docker images; their availability and compatibility with a custom password must be verified before deployment. This edition has not been deployed or integration-tested.
- Do not publish without permission from the relevant code owners.

---

# Deployment Documentation

This README covers deployment stages A, B, C and D.
Sections A, B and C explain our earlier deployment stages,
while the current code implements Section D, which is the
highest level we completed.

# Services


## Backend
This is the Backend Posts Service. It is responsible for talking to the Posts DB, and exposing an internal HTTP API for managing Posts.

### Environment Variables
| Environment Variable | Purpose                                                 |
|----------------------|---------------------------------------------------------|
| PORT                 | Which port will the service listen on for HTTP requests |
| DB_USER              | Username for connecting to the Backend DB               |
| DB_PASSWORD          | Password for connecting to the Backend DB               |
| DB_HOST              | Hostname/Network address for the Backend DB             |

### Image
The Backend service image is available at `rmit-computing-technologies/sdo-2026:backend`.

### Dependencies
The Backend service depends on a PostgreSQL database, with the required migrations. An image for this has been provided, available at `rmit-computing-technologies/sdo-2026:db`.

### Database Configuration
The PostgreSQL Databse container also requires some environment variables to be configured.

|  Environment Variable        |  Purpose                                                  |
|------------------------------|-----------------------------------------------------------|
|  POSTGRES_USER               | Username for the Backend Service to use to connect        |
|  POSTGRES_PASSWORD           | Password for the Backend Service to use to connect        |
|  POSTGRES_DB                 | "posts"                                                   |

## Frontend
This is the Frontend Posts Service. It is responsible for serving a UI to users over HTTP. This UI allows them to view and manage Posts.

### Environment Variables
| Environment Variable | Purpose                                                 |
|----------------------|---------------------------------------------------------|
| PORT                 | Which port will the service listen on for HTTP requests |
| BACKEND_URL          | Fully qualified URL for reaching the Backend Service    |

### Image
The Frontend service image is available at `rmit-computing-technologies/sdo-2026:frontend`.


# Running The Services Locally (In Docker)
1. Run `docker compose up -d` to start the two services, and a postgres database container.
2. View the Frontend Posts Service at `http://localhost:8081`, and the Backend Posts Service at `http://localhost:8080`.

# Deploying The Services

The services can be deployed to EC2. 

Each container needs: 
- The correct environment variables configured (refer to the above sections)
- Security Groups will need to be configured to allow traffic to reach the instances. 
    - They will also need to be configured to allow the instances to talk to each other, if the services are deployed on different instances.
    - The PostgreSQL database receives inbound traffic on port `5432`
    - The ports used by the Backend and Frontend services are configurable through the `PORT` environment variable. Otherwise, it will default to port `8081`.


# Section A Deployment

## Overview

Section A automates the deployment of the Posts application's Backend and Database services onto a single AWS EC2 instance.

The solution uses:

- Terraform to provision the AWS infrastructure.
- Ansible to configure the EC2 instance and deploy the Docker containers.
- Docker to run the Backend and PostgreSQL Database services.
- A Bash script to automate the complete deployment process.

The Backend service is publicly reachable on port 8080 and communicates with the Database container through a private Docker network.

## Architecture

The Section A deployment uses one EC2 instance.

The architecture is:

```text
Internet
   |
   | HTTP :8080
   v
EC2 Instance
   |
   +-- Backend Container
   |      |
   |      | Docker Network
   |      v
   +-- PostgreSQL Database Container

```

## Terraform Infrastructure

Terraform is used to provision the AWS infrastructure required for Section A.

The Terraform configuration is stored in:

```text
terraform/
├── main.tf
├── variables.tf
└── outputs.tf
```

Terraform creates:

- One Ubuntu EC2 instance.
- One AWS security group.
- One AWS EC2 key pair.
- An inbound SSH rule on port `22`.
- An inbound HTTP rule on port `8080`.
- Outbound Internet access for the EC2 instance.

Port `22` is required so that Ansible can connect to the EC2 instance using SSH.

Port `8080` is publicly accessible so that the Backend service can receive HTTP requests from the Internet.

The PostgreSQL port `5432` is not exposed publicly because the Database only needs to communicate with the Backend container.

Terraform also outputs the EC2 instance ID, public IP address and public DNS name.


## Ansible Configuration

Ansible is used to configure the EC2 instance after Terraform creates it.

The Ansible playbook is stored at:

```text
ansible/deploy.yml
```

The playbook performs the following tasks:

1. Updates the Ubuntu package cache.
2. Installs Docker and the required Python Docker package.
3. Ensures the Docker service is running.
4. Creates a Docker network named `posts-network`.
5. Starts the PostgreSQL Database container.
6. Starts the Backend container.
7. Publishes the Backend service on port `8080`.

The Docker images used for Section A are:

```text
liamrmit/sdo-2026:db
liamrmit/sdo-2026:backend
```

The Backend container is configured with:

```text
PORT=8080
DB_USER=foo-user
DB_PASSWORD=<your-database-password>
DB_HOST=posts-db
```

The Backend uses the Docker container name `posts-db` as the Database hostname because both containers are connected to the same Docker network.

## Automated Deployment

The deployment is automated using:

```text
deploy.sh
```

The script performs the following steps:

1. Checks that the required tools are installed.
2. Checks that the AWS credentials are valid.
3. Creates the SSH key if it does not already exist.
4. Runs `terraform init`.
5. Runs `terraform validate`.
6. Runs `terraform apply`.
7. Gets the EC2 public IP address from the Terraform output.
8. Generates the Ansible inventory automatically.
9. Waits until the EC2 instance is available through SSH.
10. Runs the Ansible playbook.
11. Verifies that the Backend service is healthy.

This allows the Section A infrastructure and application services to be deployed using one command.

## AWS Credentials and SSH Key

AWS Learner Lab credentials are stored locally in:

```text
~/.aws/credentials
```

The AWS region is configured in:

```text
~/.aws/config
```

AWS credentials are not stored in the GitHub repository.

The SSH private key used to access the EC2 instance is also stored outside the repository:

```text
~/.ssh/cosc2759-a2
```

## Running the Deployment

Before running the deployment, the AWS Learner Lab must be started and the current AWS credentials must be configured.

The AWS credentials can be checked using:

```bash
aws sts get-caller-identity
```

From the root of the repository, run:

```bash
./deploy.sh
```

The script provisions the AWS infrastructure and deploys the Backend and Database containers.

A successful deployment should show output similar to:

```text
Backend is healthy.
Deployment successful.
Backend URL: http://<EC2-PUBLIC-IP>:8080/status
```


## Verifying the Deployment

The Backend status can be checked using:

```bash
curl "http://$(terraform -chdir=terraform output -raw public_ip):8080/status"
```

A successful response should look similar to:

```json
{
  "status": "OK",
  "service": "backend",
  "db": "OK"
}
```

The value:

```text
"db": "OK"
```

confirms that the Backend can successfully communicate with the PostgreSQL Database.

Receiving this response through the EC2 public IP also confirms that the Backend is publicly reachable.


## Removing the Infrastructure

When the AWS infrastructure is no longer required, it can be removed using:

```bash
terraform -chdir=terraform destroy
```

Terraform displays the resources that will be removed and asks for confirmation.

Enter:

```text
yes
```

to destroy the resources.


# Section B Deployment

## Overview

Section B extends the Section A deployment by adding the Frontend service to the same EC2 instance.

The Frontend is deployed as a Docker container and is publicly accessible on port `8081`.

The Frontend communicates with the Backend through the private Docker network created during the deployment.

## Architecture

```text
Internet
   |
   | HTTP :8081
   v
EC2 Instance
   |
   +-- Frontend Container
   |        |
   |        | Docker Network
   |        v
   +-- Backend Container
   |        |
   |        v
   +-- PostgreSQL Database Container


```

## Frontend Configuration

The Frontend container uses the following environment variables:

```text
PORT=8081
BACKEND_URL=http://posts-backend:8080
```

`PORT=8081` configures the Frontend service to listen on port `8081`.

`BACKEND_URL` tells the Frontend how to reach the Backend service.

The value:

```text
http://posts-backend:8080
```

uses the Backend container name because both containers are connected to the same Docker network.

The Frontend Docker image used is:

```text
liamrmit/sdo-2026:frontend
```

## Terraform Network Configuration

Terraform is extended to allow inbound TCP traffic on port `8081`.

This allows the Frontend application to be accessed from the public Internet.

The EC2 security group allows:

```text
22    SSH access
8080  Backend HTTP
8081  Frontend HTTP
```

The PostgreSQL Database port `5432` is not exposed directly to the public Internet because it only needs to communicate with the Backend container.

## Ansible Deployment

The Ansible playbook is extended to deploy the Frontend container.

The Frontend container:

- Runs on port `8081`.
- Connects to the `posts-network` Docker network.
- Uses `posts-backend` as the Backend hostname.
- Uses the `unless-stopped` restart policy.

The application communication path is:

```text
Frontend :8081
     |
     v
Backend :8080
     |
     v
PostgreSQL :5432
```

Ansible is used to configure the EC2 instance and deploy the containers after Terraform creates the AWS infrastructure.


## Automated Deployment

The existing `deploy.sh` script is also used for Section B.

The script:

1. Checks the AWS credentials.
2. Runs Terraform to create the infrastructure.
3. Gets the EC2 public IP address.
4. Generates the Ansible inventory.
5. Waits for SSH access.
6. Runs the Ansible playbook.
7. Deploys the Database, Backend and Frontend containers.
8. Checks the Backend status.
9. Checks the Frontend status.

A successful deployment should show output similar to:

```text
Backend is healthy.
Frontend is healthy.
Deployment successful.
Backend URL: http://<EC2-PUBLIC-IP>:8080/status
Frontend URL: http://<EC2-PUBLIC-IP>:8081
```

## Verifying the Frontend

The Frontend status can be checked using:

```bash
curl "http://$(terraform -chdir=terraform output -raw public_ip):8081/status"
```

A successful response should look similar to:

```json
{
  "status": "OK",
  "service": "frontend"
}
```

The Frontend application can also be opened in a browser using:

```text
http://<EC2-PUBLIC-IP>:8081
```

The application displays the Backend and Database connection status.

When both status indicators are green, this confirms that the full communication path is working:

```text
Frontend -> Backend -> PostgreSQL Database
```

## Removing the Infrastructure

The AWS infrastructure can be removed using:

```bash
terraform -chdir=terraform destroy
```

Type:

```text
yes
```

when Terraform asks for confirmation.


# Section C Deployment

## Overview

For Section C, we improved our deployment by separating the Frontend, Backend and Database into three different AWS EC2 instances.

The main goal was to make the application more secure and keep each service separate. We also used GitHub Actions to automate the deployment process instead of running everything manually.

## Infrastructure

We used Terraform to create three EC2 instances:

Frontend EC2: Runs the Frontend Docker container on port 8081.
Backend EC2: Runs the Backend Docker container on port 8080.
Database EC2: Runs the PostgreSQL Docker container on port 5432.

Each service runs on its own EC2 instance instead of sharing the same server.
Terraform was also used to configure the security groups and networking rules for each instance.

## Network Security

For Section C, we configured separate security groups to control access between the services.

The Frontend was publicly accessible through port 8081.
The Backend only accepted application traffic on port 8080 from the Frontend security group.
The Database only accepted connections on port 5432 from the Backend security group.
SSH access on port 22 was restricted to a specific public IP address using a /32 CIDR range.

This helped prevent users from directly accessing the Backend and Database through the Internet.

## Automated Deployment

We used GitHub Actions to automate the Section C deployment.

The earlier workflow ran on pushes to the main branch. The current workflow is triggered manually using `workflow_dispatch`, with options to plan, deploy or destroy infrastructure. It defaults to plan to avoid unintended AWS changes.

The deployment process involved:

1.Using Terraform to create the AWS infrastructure.
2.Retrieving the public and private IP addresses of the EC2 instances.
3.Generating an Ansible inventory file.
4.Using Ansible to configure the instances and deploy the Docker containers.
5.Checking that the services were running correctly.

We also stored AWS credentials and the SSH private key in GitHub Secrets instead of including them directly in the repository.

## Testing

After deploying Section C, we tested the application to confirm that all three services could communicate correctly.
We opened the Frontend using its public IP address and confirmed that the Posts application loaded successfully.

We also checked that:

The Frontend could communicate with the Backend.
The Backend could connect to the PostgreSQL Database.
The Backend health check worked through the private network.
Direct access to the Backend through its public IP address on port 8080 was blocked.
GitHub Actions could automatically deploy the application successfully.

After completing the tests, we used the GitHub Actions destroy option to remove the AWS resources and avoid unnecessary Learner Lab usage.

## Summary

Section C allowed us to improve our deployment by using three separate EC2 instances, stronger network security and automated deployment with GitHub Actions.

This deployment was later extended in Section D by adding multiple Frontend and Backend instances with Application Load Balancers.

# Section D Deployment

## Overview

Section D extends the deployment by running multiple Frontend and Backend instances behind Application Load Balancers. The Database remains on one EC2 instance.

## Architecture

The public Frontend Application Load Balancer listens on port `8081` and distributes requests across two Frontend EC2 instances in separate Availability Zones. The Frontend instances send Backend requests to a private Backend Application Load Balancer on port `8080`. The Backend load balancer distributes requests across two Backend EC2 instances in separate Availability Zones.

The Backend instances connect to the PostgreSQL Database on the Database EC2 instance through port `5432`.

The request path is:

```text
Internet
   |
   | HTTP :8081
   v
Public Frontend ALB
   |
   +-- Frontend EC2 instance 1
   |
   +-- Frontend EC2 instance 2
             |
             | HTTP :8080
             v
       Private Backend ALB
             |
             +-- Backend EC2 instance 1
             |
             +-- Backend EC2 instance 2
                       |
                       | PostgreSQL :5432
                       v
                 Database EC2 instance
```

The public Internet can reach the Frontend ALB. Frontend instances accept application traffic from that ALB, and Backend instances accept application traffic from the private Backend ALB. The Database accepts PostgreSQL traffic from the Backend security group. SSH is restricted to the deployment runner.

Both ALBs use the `/status` endpoint to check the health of their targets. The Terraform configuration for the S3 remote state is in `terraform/backend.tf`.

## Automated Deployment

The current workflow uses manual dispatch only, with plan, deploy and destroy options. It configures AWS credentials from GitHub Actions Secrets and runs `deploy.sh`.

The deployment script provisions the infrastructure with Terraform, creates Ansible inventory groups for both Frontend and Backend instances, and deploys the services with Ansible. It waits until both Backend targets and both Frontend targets are healthy. It then checks the Backend status through the private ALB, the Frontend status through the public ALB, and the Posts page through both load balancers.

## Verifying the Deployment

After deployment, get the public Frontend ALB address with:

```bash
FRONTEND_ALB_DNS=$(terraform -chdir=terraform output -raw frontend_alb_dns_name)
echo "http://$FRONTEND_ALB_DNS:8081"
```

Open the printed address in a browser. The Frontend status endpoint can be checked with:

```bash
curl "http://$FRONTEND_ALB_DNS:8081/status"
```

A successful deployment also confirms that both ALB target groups are healthy and that the Posts page can make requests through the Frontend and Backend load balancers.

## Terraform State

Terraform stores its state in the encrypted S3 remote backend configured in `terraform/backend.tf`, with the bucket supplied at initialization. The state key is kept stable so later deployments use the same state.

## Removing the Infrastructure

The AWS infrastructure can be removed using:

```bash
terraform -chdir=terraform destroy
```

Type:

```text
yes
```

when Terraform asks for confirmation.
