import boto3

ram_client = boto3.client('ram')
pca_client = boto3.client('acm-pca')

# Lookup pace-ca-g1 shared resource from RAM, Assumes there will only be one pace-ca-g1 shared resource
shares = ram_client.get_resource_shares(
    resourceOwner='OTHER-ACCOUNTS',
    name='pace-ca-g1',
    resourceShareStatus='ACTIVE'
)['resourceShares']

share_arn = shares[0]['resourceShareArn']

# Get the PCA ARN
resources = ram_client.list_resources(
    resourceOwner='OTHER-ACCOUNTS',
    resourceShareArns=[share_arn],
    resourceType='acm-pca:certificate-authority'
)['resources']

pca_arn = resources[0]['arn']

# Get the CA certificate and chain from PCA
ca_response = pca_client.get_certificate_authority_certificate(
    CertificateAuthorityArn=pca_arn
)

ca_cert = ca_response['Certificate']
cert_chain = ca_response.get('CertificateChain')

# Write CA certificate to datadog certificate directory
ca_bundle = f"{ca_cert}\n{cert_chain}\n" if cert_chain else f"{ca_cert}\n"
datadog_path = "/etc/datadog/certs/pace-ca.pem"
with open(datadog_path, 'w', encoding='utf-8') as f:
    f.write(ca_bundle)
