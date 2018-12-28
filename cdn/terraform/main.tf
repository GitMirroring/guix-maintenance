# Provider documentation: https://www.terraform.io/docs/providers/aws
#
# Some AWS credentials documentation:
# https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-profiles.html
#
# You must set up an AWS Credentials file to use the AWS provider.
# For example, you might put the following in ~/.aws/credentials:
#
#   [guix]
#   aws_access_key_id=ACCESS_KEY_ID
#   aws_secret_access_key=SECRET_ACCESS_KEY
#
# Then you can invoke "terraform" like this to use the credentials:
#
#   AWS_PROFILE=guix AWS_DEFAULT_REGION=us-west-2 terraform apply
#
# The first environment variable tells the AWS provider to look for a
# "profile" named "guix".  You can use any profile name you want, but
# it needs to match the profile name in the AWS credentials file.
#
# The second environment variable tells the AWS provider what region
# to use.  For global services like IAM or CloudFront, you can use any
# region, but you might get better performance when using a region
# that is geographically close to you.  If we ever use any services
# that are not global (e.g., EC2), then the region will specify where
# those resources (e.g., EC2 instances) will exist.

provider "aws" {}

# A friendly name for our account.  This is displayed in various
# places, such as the AWS Management Console.

resource "aws_iam_account_alias" "alias" {
  account_alias = "guix"
}

# Encourage good password hygiene.

resource "aws_iam_account_password_policy" "strict" {
  minimum_password_length = 20
  require_lowercase_characters = true
  require_numbers = true
  require_uppercase_characters = true
  require_symbols = true
  allow_users_to_change_password = true
  password_reuse_prevention = 1
}

# The administrators group.

resource "aws_iam_group" "administrators" {
  name = "administrators"
}
resource "aws_iam_group_policy_attachment" "administrators-policy-attachment" {
  group      = "${aws_iam_group.administrators.name}"
  # This is a "managed policy".  See:
  # https://docs.aws.amazon.com/IAM/latest/UserGuide/access_policies_job-functions.html#jf_administrator
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}
resource "aws_iam_group_membership" "administrators-membership" {
  name = "administrators-membership"
  users = [
    "${aws_iam_user.marusich.name}",
    "${aws_iam_user.civodul.name}",
    "${aws_iam_user.rekado.name}",
  ]
  group = "${aws_iam_group.administrators.name}"
}

# The administrators themselves.

# Note that if we don't set force_destroy to true, then Terraform
# might fail to delete the user when we remove it: See:
# https://github.com/hashicorp/terraform/issues/8621

# Chris Marusich <cmmarusich@gmail.com>

resource "aws_iam_user" "marusich" {
  name = "marusich"
  force_destroy = true
}
resource "aws_iam_access_key" "marusich-access-key-1" {
  user = "${aws_iam_user.marusich.name}"
  pgp_key = "${var.pgp_key_marusich}"
}
resource "aws_iam_user_login_profile" "marusich-login-profile" {
  user    = "${aws_iam_user.marusich.name}"
  pgp_key = "${var.pgp_key_marusich}"
}

output "marusich-name" {
  value = "${aws_iam_user.marusich.name}"
}
output "marusich-password" {
  value = "${aws_iam_user_login_profile.marusich-login-profile.encrypted_password}"
}
output "marusich-access-key-1-id" {
  value = "${aws_iam_access_key.marusich-access-key-1.id}"
}
output "marusich-access-key-1-secret" {
  value = "${aws_iam_access_key.marusich-access-key-1.encrypted_secret}"
}

# Ludovic Courtès <ludo@gnu.org>

resource "aws_iam_user" "civodul" {
  name = "civodul"
  force_destroy = true
}
resource "aws_iam_access_key" "civodul-access-key-1" {
  user = "${aws_iam_user.civodul.name}"
  pgp_key = "${var.pgp_key_civodul}"
}
resource "aws_iam_user_login_profile" "civodul-login-profile" {
  user    = "${aws_iam_user.civodul.name}"
  pgp_key = "${var.pgp_key_civodul}"
}

output "civodul-name" {
  value = "${aws_iam_user.civodul.name}"
}
output "civodul-password" {
  value = "${aws_iam_user_login_profile.civodul-login-profile.encrypted_password}"
}
output "civodul-access-key-1-id" {
  value = "${aws_iam_access_key.civodul-access-key-1.id}"
}
output "civodul-access-key-1-secret" {
  value = "${aws_iam_access_key.civodul-access-key-1.encrypted_secret}"
}

# Ricardo Wurmus <rekado@elephly.net>

resource "aws_iam_user" "rekado" {
  name = "rekado"
  force_destroy = true
}
resource "aws_iam_access_key" "rekado-access-key-1" {
  user = "${aws_iam_user.rekado.name}"
  pgp_key = "${var.pgp_key_rekado}"
}
resource "aws_iam_user_login_profile" "rekado-login-profile" {
  user    = "${aws_iam_user.rekado.name}"
  pgp_key = "${var.pgp_key_rekado}"
}

output "rekado-name" {
  value = "${aws_iam_user.rekado.name}"
}
output "rekado-password" {
  value = "${aws_iam_user_login_profile.rekado-login-profile.encrypted_password}"
}
output "rekado-access-key-1-id" {
  value = "${aws_iam_access_key.rekado-access-key-1.id}"
}
output "rekado-access-key-1-secret" {
  value = "${aws_iam_access_key.rekado-access-key-1.encrypted_secret}"
}

# CloudFront

resource "aws_cloudfront_distribution" "berlin-mirror" {
  enabled = true
  comment = "Distributed caching proxy for berlin.guixsd.org"
  origin {
    domain_name = "berlin.guixsd.org"
    origin_id = "berlin.guixsd.org"
    custom_origin_config {
      http_port = 80 # Required, but not used.
      https_port = 443
      # Always use TLS when forwarding requests to the origin.
      origin_protocol_policy = "https-only"
      origin_ssl_protocols = ["TLSv1.2"]
      origin_keepalive_timeout = 60
      origin_read_timeout = 60
    }
  }
  # The CNAME that will point to this CloudFront distribution.
  aliases = ["ci.guix.info"]
  is_ipv6_enabled = true
  # This is actually the_maximum HTTP version to support. See:
  # https://www.terraform.io/docs/providers/aws/r/cloudfront_distribution.html#http_version
  http_version = "http2"
  # Serve requests from all edge locations.
  price_class = "PriceClass_All"
  # Do not restrict access.
  restrictions { geo_restriction { restriction_type = "none" }}
  # When deleting the distribution, actually delete it.  See:
  # https://www.terraform.io/docs/providers/aws/r/cloudfront_distribution.html#retain_on_delete
  retain_on_delete = false
  default_cache_behavior {
    # Only allow "read" verbs.
    allowed_methods = ["GET", "HEAD"]
    cached_methods = ["GET", "HEAD"]
    # The origin will compress data when necessary.
    compress = false
    # Cache responses that lack a Cache-Control header.
    default_ttl = 86400 # 1 day
    # When deciding whether or not to cache a response, ignore any
    # cookies, headers, or query strings that the client included in
    # their request.  This should increase the cache hit rate.  In
    # addition, this also causes CloudFront to omit these values
    # when forwarding the request to the custom origin. See:
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/ConfiguringCaching.html
    forwarded_values {
      cookies { forward = "none" }
      query_string = false
    }
    # Generally speaking, respect any Cache-Control or Expires
    # headers that the origin includes in its responses.  The
    # exception is that if a Cache-Control or Expires header says to
    # cache the result for more than 1 year, we ignore that and only
    # cache the result for 1 year at most.  Honestly, though, it
    # seems unrealistic to expect CloudFront to actually keep the
    # cached response for an entire year in that case.  See:
    # https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/Expiration.html
    max_ttl = 31536000 # 365 days
    min_ttl = 0
    target_origin_id = "berlin.guixsd.org"
    viewer_protocol_policy = "https-only"
  }
  # TODO: Maybe add more behaviors for specific paths/prefixes.
  # ordered_cache_behavior {}
  # TODO: Maybe set a caching behavior for error responses.
  # custom_error_response {}
  # TODO: Integrate with ACM.
  viewer_certificate {
    cloudfront_default_certificate = true
    # This is the only option when using the default CloudFront
    # certificate.  See:
    # https://www.terraform.io/docs/providers/aws/r/cloudfront_distribution.html#viewer-certificate-arguments
    # https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_ViewerCertificate.html
    minimum_protocol_version = "TLSv1"
  }
}

output "berlin-mirror-id" {
  value = "${aws_cloudfront_distribution.berlin-mirror.id}"
}
output "berlin-mirror-status" {
  value = "${aws_cloudfront_distribution.berlin-mirror.status}"
}
output "berlin-mirror-domain-name" {
  value = "${aws_cloudfront_distribution.berlin-mirror.domain_name}"
}
