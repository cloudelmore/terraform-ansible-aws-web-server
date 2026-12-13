# Trust policy: only the EC2 service can assume this role
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "web" {
  name               = "${var.project_name}-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

# Permissions: list, read and write this one bucket, nothing else
data "aws_iam_policy_document" "site_bucket_access" {
  statement {
    sid       = "ListSiteBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.site.arn]
  }

  statement {
    sid       = "ReadWriteSiteObjects"
    actions   = ["s3:GetObject", "s3:GetObjectTagging", "s3:PutObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]
  }
}

resource "aws_iam_role_policy" "site_bucket_access" {
  name   = "${var.project_name}-s3-access"
  role   = aws_iam_role.web.id
  policy = data.aws_iam_policy_document.site_bucket_access.json
}

# The instance profile is the container that attaches a role to an EC2 instance
resource "aws_iam_instance_profile" "web" {
  name = "${var.project_name}-instance-profile"
  role = aws_iam_role.web.name
}
