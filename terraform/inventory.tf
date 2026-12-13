# Terraform writes the Ansible inventory, so the two tools never get out of sync
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../ansible/inventory.ini"
  file_permission = "0644"

  content = templatefile("${path.module}/templates/inventory.ini.tftpl", {
    public_ip        = aws_eip.web.public_ip
    private_key_path = var.private_key_path
    s3_bucket        = aws_s3_bucket.site.bucket
    region           = var.region
  })
}
