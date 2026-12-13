output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.web.id
}

output "public_ip" {
  description = "Elastic IP of the web server"
  value       = aws_eip.web.public_ip
}

output "website_url" {
  description = "URL of the Hello, World page"
  value       = "http://${aws_eip.web.public_ip}"
}

output "ssh_command" {
  description = "SSH into the server"
  value       = "ssh -i ${var.private_key_path} ubuntu@${aws_eip.web.public_ip}"
}

output "s3_bucket_name" {
  description = "Bucket that stores site backups"
  value       = aws_s3_bucket.site.bucket
}
