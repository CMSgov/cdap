import os
import pwd
import sys
import tempfile
import boto3
from botocore.exceptions import ClientError, CredentialRetrievalError, NoCredentialsError, PartialCredentialsError

# Get AWS Region, set to us-east-1 if not found
GET_REGION = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "us-east-1"
# Name of RAM resource to lookup
SHARE_NAME = "pace-ca-g1"
# Path to DD Entrypoint file
DATADOG_ENTRYPOINT = "/home/dog/scripts/s6-init.sh"
TARGET_USER = "dog"
# Path to DD cert (must be writable by the dog user; must match SSL_CERT_FILE in the Dockerfile)
CERT_DIR = os.environ.get("CERT_DIR", "/etc/datadog/certs")
CERT_PATH = os.path.join(CERT_DIR, "pace-ca.pem")

def write_ca_bundle(ca_bundle: str) -> None:
    # Directory is created and owned by dog in the image; do not create it here
    with open(CERT_PATH, "w", encoding="utf-8") as f: 
        f.write(ca_bundle)
        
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

def switch_to_user(username: str) -> None:
    """Drop root privileges and switch to the specified user."""
    pw_record = pwd.getpwnam(username)
    
    # 1. Set supplementary groups and primary GID (must be done before setuid)
    os.initgroups(username, pw_record.pw_gid)
    os.setgid(pw_record.pw_gid)
    
    # 2. Drop root UID
    os.setuid(pw_record.pw_uid)
    
    # 3. Update environment variables so Datadog/s6 scripts find the right home/user
    os.environ["HOME"] = pw_record.pw_dir
    os.environ["USER"] = username
    os.environ["LOGNAME"] = username

def main() -> None:
    fetch_ca_certificate()

    # Only drop privileges if currently running as root
    if os.geteuid() == 0:
        switch_to_user(TARGET_USER)
    os.execv(DATADOG_ENTRYPOINT, [DATADOG_ENTRYPOINT])
    
if __name__ == "__main__":
    main()

