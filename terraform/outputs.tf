output "instance_ids" {
  description = "EC2 instance IDs for all services"
  value = merge(
    {
      for name, instance in aws_instance.services :
      name => instance.id
    },
    {
      backend  = [for instance in aws_instance.backend : instance.id]
      frontend = [for instance in aws_instance.frontend : instance.id]
    }
  )
}

output "public_ips" {
  description = "Public IP addresses of the EC2 instances"
  value = merge(
    {
      for name, instance in aws_instance.services :
      name => instance.public_ip
    },
    {
      backend  = [for instance in aws_instance.backend : instance.public_ip]
      frontend = [for instance in aws_instance.frontend : instance.public_ip]
    }
  )
}

output "private_ips" {
  description = "Private IP addresses used for communication between services"
  value = merge(
    {
      for name, instance in aws_instance.services :
      name => instance.private_ip
    },
    {
      backend  = [for instance in aws_instance.backend : instance.private_ip]
      frontend = [for instance in aws_instance.frontend : instance.private_ip]
    }
  )
}

output "backend_alb_dns_name" {
  description = "Private DNS name of the Backend Application Load Balancer"
  value       = aws_lb.backend.dns_name
}

output "backend_target_group_arn" {
  description = "Target group ARN used to verify Backend target health"
  value       = aws_lb_target_group.backend.arn
}

output "frontend_alb_dns_name" {
  description = "Public DNS name of the frontend Application Load Balancer"
  value       = aws_lb.frontend.dns_name
}

output "frontend_target_group_arn" {
  description = "Target group ARN used to verify frontend target health"
  value       = aws_lb_target_group.frontend.arn
}
