output "state_bucket_name" {
  description = "Bucket for the backend block of base/ and eks/"
  value       = aws_s3_bucket.state.id
}
