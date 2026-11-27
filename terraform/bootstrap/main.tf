data "aws_caller_identity" "current" {}

# Bucket names are global. The account ID makes this name unique.
resource "aws_s3_bucket" "state" {
  bucket = "laravel-k8s-aws-tfstate-${data.aws_caller_identity.current.account_id}"

  # terraform destroy must not delete the state of base/ and eks/.
  lifecycle {
    prevent_destroy = true
  }
}

# Old state versions stay available: a broken state can be restored.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# State can contain passwords. It must never become public.
resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
