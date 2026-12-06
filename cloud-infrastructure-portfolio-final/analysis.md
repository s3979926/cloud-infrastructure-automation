> Historical assignment analysis. The original workflow ran on push; the portfolio edition uses manual dispatch. Results below have not been revalidated for this edition.

# Assignment 2 - Analysis

## Section A

### Analysis of the Problem

The main task in Section A was to deploy the Backend and PostgreSQL Database of the Posts application to AWS EC2. We needed to make the deployment process automated instead of setting up everything manually.

If we did everything manually, we would have to create the EC2 instance, configure the server, install Docker and start the containers ourselves. This would take more time and could also cause mistakes, especially when we need to deploy the application again.

To solve this problem, we used Terraform, Ansible and a Bash script to automate the deployment process.

### Explanation and Justification of the Solution

For Section A, we used Terraform to create the AWS EC2 instance and configure the security group. Using Terraform made it easier to manage the infrastructure because we could define the resources in code instead of creating them one by one in the AWS Console.Then used Ansible to deploy the Backend and PostgreSQL containers using Docker. This helped us set up the application services automatically and made sure the Backend could connect to the Database.

We also created a deploy.sh script to bring everything together. The script checks the required tools and AWS credentials, runs Terraform, waits for the EC2 instance to be ready, and then runs the Ansible playbook to deploy the containers.

After completing the deployment, we tested the Backend using its status endpoint. The result showed that the Backend was running and the Database connection was working correctly. We also confirmed that the Backend could be accessed publicly through port 8080, as required for Section A.


## SECTION B

### Analysis of the Problem

The main task in Section B was to add the Frontend to the Posts application and make sure it could communicate with the Backend and Database.In Section A, we only deployed the Backend and PostgreSQL Database. However, users also need a Frontend so they can interact with the application through a web browser instead of accessing the Backend directly.

The goal of Section B was to deploy the Frontend, make it publicly accessible and ensure that all three services could work together correctly.

### Explanation and Justification of the Solution

For Section B, we extended our deployment to include the Frontend Docker container. We used Ansible to automate the container deployment instead of installing and starting it manually.

The Frontend was configured to run on port 8081 so users could access the Posts application through a web browser. We also configured the connection between the Frontend and Backend, allowing the Frontend to request and display data from the application.Terraform was used to manage the required AWS infrastructure and network access. This helped make sure the Frontend was accessible from the Internet. After the deployment, we opened the Frontend in our browser to check that the application was working. We tested the Posts page and confirmed that we could add and view posts. We also checked the application status, which showed that the Backend was running and its connection to the PostgreSQL Database was healthy.

## SECTION C

### Analysis of the Problem

The main task in Section C was to improve our deployment by running the Frontend, Backend and PostgreSQL Database on three separate AWS EC2 instances.In Section B, we focused on getting the application running and making sure the services could communicate with each other. However, we also needed to improve how the infrastructure was organised and automate the deployment through GitHub Actions.

The goal was to separate the application services, configure the network connections correctly and make sure the whole deployment could run automatically without setting everything up manually.

### Explanation and Justification of the Solution

We used Terraform to create three separate EC2 instances for the Frontend, Backend and Database. We chose this approach because separating the services makes the infrastructure more organised and allows us to control the network access for each service.

We configured the AWS security groups so that only the Frontend application was publicly accessible on port 8081. The Frontend could communicate with the Backend privately on port 8080, while the Backend could connect to PostgreSQL on port 5432. We also restricted SSH access to the IP address used by the deployment machine.

We used Ansible and Docker to deploy the correct containers to each EC2 instance. The deploy.sh script was updated to automate the infrastructure setup, generate the Ansible inventory and check that the services were working correctly. The Backend health check was also updated to use the private network instead of accessing the Backend publicly. Then created a GitHub Actions workflow to automate the deployment process. The workflow runs automatically when changes are pushed to the main branch. It uses Terraform to provision the AWS infrastructure and runs the Bash script and Ansible to deploy the application. We stored the AWS credentials in GitHub Actions Secrets instead of putting them directly in the repository.After completing the implementation, we tested the automatic deployment through GitHub Actions. 

The workflow completed successfully, and we confirmed that the Frontend was accessible through the browser. The deployment logs also showed that the Backend and Database were healthy. We checked that the Backend could not be accessed publicly on port 8080 and verified that the security group only allowed access from the Frontend.Finally, we tested the destroy operation through GitHub Actions, which successfully removed the 16 Terraform managed AWS resources.


## SECTION D

### Analysis of the Problem

Section D builds on our deployment in Sections A, B and C. The Frontend and Backend services need to run on multiple instances so that requests can be distributed if one instance is unavailable. The application also needs to keep its Terraform state in an S3 remote backend.

### Explanation and Justification of the Solution

We used Terraform to create two Frontend EC2 instances and a public Application Load Balancer. The load balancer listens on port 8081 and distributes requests across both Frontend instances in separate Availability Zones. This gives users one public address for the Frontend.

We also created two Backend EC2 instances behind a private Application Load Balancer on port 8080. The Frontend sends requests to this load balancer, which distributes them across the Backend instances. The Backend instances connect to the single Database EC2 instance on port 5432. Security groups restrict application traffic so that users reach the Frontend through its load balancer, the Frontend reaches the Backend through its private load balancer, and only the Backend can access PostgreSQL.

The Ansible playbook deploys the Backend and Frontend containers to every instance in their inventory groups. The GitHub Actions workflow runs on pushes to the main branch and uses GitHub Actions Secrets for AWS credentials. The deployment script checks that both Backend targets and both Frontend targets become healthy, checks the Backend and Database through the private load balancer, and requests the Posts page through both load balancers.

Terraform uses the existing encrypted S3 remote backend for its state. Keeping the state in S3 allows deployment runs to use the same infrastructure state.

The Section D deployment completed successfully. Both load balancers reported two healthy targets, and the deployment checks confirmed that the Frontend could load the Posts page through the Backend load balancer.
