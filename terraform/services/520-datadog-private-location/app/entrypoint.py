import os
import sys
import boto3
from botocore.exceptions import ClientError, CredentialRetrievalError, NoCredentialsError, PartialCredentialsError

# Get AWS Region, set to us-east-1 if not found
GET_REGION = os.environ.get("AWS_DEFAULT_REGION", "us-east-1")
# Name of RAM resource to lookup
SHARE_NAME = "pace-ca-g1"
# Path to DD Entrypoint file
DATADOG_ENTRYPOINT = "/home/dog/scripts/s6-init.sh"
# Path to DD cert
CERT_PATH = "/etc/datadog/certs/pace-ca.pem"

import os
import sys
import tempfile
import boto3
from botocore.exceptions import ClientError, CredentialRetrievalError, NoCredentialsError, PartialCredentialsError

# Get AWS Region, set to us-east-1 if not found
GET_REGION = os.environ.get("AWS_DEFAULT_REGION", "us-east-1")
# Name of RAM resource to lookup
SHARE_NAME = "pace-ca-g1"
# Path to DD Entrypoint file
DATADOG_ENTRYPOINT = "/home/dog/scripts/s6-init.sh"
# Path to DD cert (must be writable by the dog user; must match SSL_CERT_FILE in the Dockerfile)
CERT_DIR = os.environ.get("CERT_DIR", "/tmp/certs")
CERT_PATH = os.path.join(CERT_DIR, "pace-ca.pem")


def write_ca_bundle(ca_bundle: str) -> None:
    os.makedirs(CERT_DIR, mode=0o755, exist_ok=True)
    # Write to a temp file in the same directory, then atomically replace
    fd, tmp_path = tempfile.mkstemp(dir=CERT_DIR, prefix=".pace-ca-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(ca_bundle)
        os.chmod(tmp_path, 0o644)  # public CA certs are not secret
        os.replace(tmp_path, CERT_PATH)
    except Exception:
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        raise

        
def fetch_ca_certificate() -> None:
    session = boto3.Session(region_name=GET_REGION)
    ram_client = session.client('ram')
    pca_client = session.client('acm-pca')

    # Validate if AWS credentials are configured
    try:
        credentials = session.get_credentials()
        if credentials is None:
            raise RuntimeError("No AWS credentials found. Configure environment variables, an AWS profile, or an IAM role.")
        credentials.get_frozen_credentials()
    except (NoCredentialsError, PartialCredentialsError, CredentialRetrievalError) as e:
        raise RuntimeError(f"Invalid or missing AWS credentials: {e}") from e

    try:
        # 1. Lookup shared resource from RAM
        shares = ram_client.get_resource_shares(
            resourceOwner="OTHER-ACCOUNTS",
            name=SHARE_NAME,
            resourceShareStatus="ACTIVE",
        ).get("resourceShares", [])

        if not shares:
            raise RuntimeError(f"No active RAM resource share found with name '{SHARE_NAME}'.")
        if len(shares) > 1:
            raise RuntimeError(f"Expected 1 active RAM share named '{SHARE_NAME}', found {len(shares)}.")

        share_arn = shares[0]["resourceShareArn"]

        # 2. Get the PCA ARN
        resources = ram_client.list_resources(
            resourceOwner="OTHER-ACCOUNTS",
            resourceShareArns=[share_arn],
            resourceType="acm-pca:certificate-authority",
        ).get("resources", [])

        if not resources:
            raise RuntimeError(f"No ACM PCA resources found in share '{share_arn}'.")
        if len(resources) > 1:
            raise RuntimeError(f"Expected 1 ACM PCA resource in share '{share_arn}', found {len(resources)}.")

        pca_arn = resources[0]["arn"]

        # 3. Get the CA certificate and chain from PCA
        ca_response = pca_client.get_certificate_authority_certificate(
            CertificateAuthorityArn=pca_arn
        )

        ca_cert = ca_response.get("Certificate", "").strip()
        if not ca_cert:
            raise RuntimeError(f"Empty certificate returned for PCA '{pca_arn}'.")

        cert_chain = ca_response.get("CertificateChain", "").strip()

    except (NoCredentialsError, PartialCredentialsError, CredentialRetrievalError) as e:
        raise RuntimeError(f"AWS credential error during API call: {e}") from e
    except ClientError as e:
        error_code = e.response.get("Error", {}).get("Code", "")
        if error_code in {"ExpiredToken", "ExpiredTokenException", "InvalidClientTokenId", "UnrecognizedClientException"}:
            raise RuntimeError(f"AWS credentials are expired or invalid ({error_code}): {e}") from e
        raise RuntimeError(f"AWS API error while fetching PCA certificate: {e}") from e

    # Write CA certificate to datadog certificate directory
    ca_bundle = f"{ca_cert}\n{cert_chain}\n" if cert_chain else f"{ca_cert}\n"
    write_ca_bundle(ca_bundle)

def main() -> None:
    fetch_ca_certificate()
    os.execv(DATADOG_ENTRYPOINT, [DATADOG_ENTRYPOINT, *sys.argv[1:]])

if __name__ == "__main__":
    main()