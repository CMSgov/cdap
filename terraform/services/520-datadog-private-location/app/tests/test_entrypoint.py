import runpy
from unittest.mock import MagicMock, patch
import pytest
from botocore.exceptions import (
    ClientError,
    CredentialRetrievalError,
    NoCredentialsError,
    PartialCredentialsError,
)

import entrypoint


@pytest.fixture
def mock_aws_session(tmp_path, monkeypatch):
    """Mocks boto3.Session and redirects CERT_PATH to a temporary file."""
    cert_file = tmp_path / "pace-ca.pem"
    monkeypatch.setattr(entrypoint, "CERT_PATH", str(cert_file))

    mock_session = MagicMock()
    mock_ram = MagicMock()
    mock_pca = MagicMock()

    def client_side_effect(service_name):
        if service_name == "ram":
            return mock_ram
        if service_name == "acm-pca":
            return mock_pca
        raise ValueError(f"Unexpected service: {service_name}")

    mock_session.client.side_effect = client_side_effect
    mock_session.get_credentials.return_value = MagicMock()

    with patch("entrypoint.boto3.Session", return_value=mock_session):
        yield {
            "session": mock_session,
            "ram": mock_ram,
            "pca": mock_pca,
            "cert_file": cert_file,
        }


def test_fetch_ca_certificate_success_with_chain(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {
        "resourceShares": [{"resourceShareArn": "arn:aws:ram:us-east-1:123456789012:resource-share/abc"}]
    }
    mock_aws_session["ram"].list_resources.return_value = {
        "resources": [{"arn": "arn:aws:acm-pca:us-east-1:123456789012:certificate-authority/xyz"}]
    }
    mock_aws_session["pca"].get_certificate_authority_certificate.return_value = {
        "Certificate": "  -----BEGIN CERTIFICATE-----\nLEAF\n-----END CERTIFICATE-----  ",
        "CertificateChain": "  -----BEGIN CERTIFICATE-----\nROOT\n-----END CERTIFICATE-----  ",
    }

    entrypoint.fetch_ca_certificate()

    expected = (
        "-----BEGIN CERTIFICATE-----\nLEAF\n-----END CERTIFICATE-----\n"
        "-----BEGIN CERTIFICATE-----\nROOT\n-----END CERTIFICATE-----\n"
    )
    assert mock_aws_session["cert_file"].read_text(encoding="utf-8") == expected


def test_fetch_ca_certificate_success_without_chain(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {
        "resourceShares": [{"resourceShareArn": "arn:share"}]
    }
    mock_aws_session["ram"].list_resources.return_value = {
        "resources": [{"arn": "arn:pca"}]
    }
    mock_aws_session["pca"].get_certificate_authority_certificate.return_value = {
        "Certificate": "-----BEGIN CERTIFICATE-----\nLEAF\n-----END CERTIFICATE-----",
    }

    entrypoint.fetch_ca_certificate()

    expected = "-----BEGIN CERTIFICATE-----\nLEAF\n-----END CERTIFICATE-----\n"
    assert mock_aws_session["cert_file"].read_text(encoding="utf-8") == expected


def test_missing_credentials_none(mock_aws_session):
    mock_aws_session["session"].get_credentials.return_value = None

    with pytest.raises(RuntimeError, match="No AWS credentials found"):
        entrypoint.fetch_ca_certificate()


@pytest.mark.parametrize(
    "exc",
    [
        NoCredentialsError(),
        PartialCredentialsError(provider="env", cred_var="AWS_SECRET_ACCESS_KEY"),
        CredentialRetrievalError(provider="imds", error_msg="timeout"),
    ],
)
def test_invalid_frozen_credentials(mock_aws_session, exc):
    mock_aws_session["session"].get_credentials.return_value.get_frozen_credentials.side_effect = exc

    with pytest.raises(RuntimeError, match="Invalid or missing AWS credentials"):
        entrypoint.fetch_ca_certificate()


def test_no_active_ram_shares(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {"resourceShares": []}

    with pytest.raises(RuntimeError, match="No active RAM resource share found"):
        entrypoint.fetch_ca_certificate()


def test_multiple_active_ram_shares(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {
        "resourceShares": [{"resourceShareArn": "arn:1"}, {"resourceShareArn": "arn:2"}]
    }

    with pytest.raises(RuntimeError, match="Expected 1 active RAM share"):
        entrypoint.fetch_ca_certificate()


def test_no_pca_resources_in_share(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {
        "resourceShares": [{"resourceShareArn": "arn:share"}]
    }
    mock_aws_session["ram"].list_resources.return_value = {"resources": []}

    with pytest.raises(RuntimeError, match="No ACM PCA resources found"):
        entrypoint.fetch_ca_certificate()


def test_multiple_pca_resources_in_share(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {
        "resourceShares": [{"resourceShareArn": "arn:share"}]
    }
    mock_aws_session["ram"].list_resources.return_value = {
        "resources": [{"arn": "arn:pca1"}, {"arn": "arn:pca2"}]
    }

    with pytest.raises(RuntimeError, match="Expected 1 ACM PCA resource"):
        entrypoint.fetch_ca_certificate()


def test_empty_certificate_returned(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.return_value = {
        "resourceShares": [{"resourceShareArn": "arn:share"}]
    }
    mock_aws_session["ram"].list_resources.return_value = {
        "resources": [{"arn": "arn:pca"}]
    }
    mock_aws_session["pca"].get_certificate_authority_certificate.return_value = {
        "Certificate": "   "
    }

    with pytest.raises(RuntimeError, match="Empty certificate returned"):
        entrypoint.fetch_ca_certificate()


def test_credential_error_during_api_call(mock_aws_session):
    mock_aws_session["ram"].get_resource_shares.side_effect = NoCredentialsError()

    with pytest.raises(RuntimeError, match="AWS credential error during API call"):
        entrypoint.fetch_ca_certificate()


@pytest.mark.parametrize(
    "error_code",
    [
        "ExpiredToken",
        "ExpiredTokenException",
        "InvalidClientTokenId",
        "UnrecognizedClientException",
    ],
)
def test_expired_or_invalid_token_client_error(mock_aws_session, error_code):
    client_err = ClientError(
        {"Error": {"Code": error_code, "Message": "Token expired"}},
        "GetResourceShares",
    )
    mock_aws_session["ram"].get_resource_shares.side_effect = client_err

    with pytest.raises(RuntimeError, match=f"AWS credentials are expired or invalid \\({error_code}\\)"):
        entrypoint.fetch_ca_certificate()


def test_generic_aws_client_error(mock_aws_session):
    client_err = ClientError(
        {"Error": {"Code": "AccessDeniedException", "Message": "Not authorized"}},
        "GetResourceShares",
    )
    mock_aws_session["ram"].get_resource_shares.side_effect = client_err

    with pytest.raises(RuntimeError, match="AWS API error while fetching PCA certificate"):
        entrypoint.fetch_ca_certificate()


def test_main_executes_datadog_entrypoint(monkeypatch):
    monkeypatch.setattr("sys.argv", ["entrypoint.py", "--arg1", "--arg2"])

    with patch("entrypoint.fetch_ca_certificate") as mock_fetch, patch("os.execv") as mock_execv:
        entrypoint.main()

        mock_fetch.assert_called_once()
        mock_execv.assert_called_once_with(
            entrypoint.DATADOG_ENTRYPOINT,
            [entrypoint.DATADOG_ENTRYPOINT, "--arg1", "--arg2"],
        )


def test_dunder_main(monkeypatch):
    monkeypatch.setattr("sys.argv", ["entrypoint.py"])

    with patch("boto3.Session") as mock_session_cls, patch("os.execv") as mock_execv, patch(
        "builtins.open", create=True
    ):
        mock_session = mock_session_cls.return_value
        mock_ram = MagicMock()
        mock_pca = MagicMock()
        mock_session.client.side_effect = lambda svc: mock_ram if svc == "ram" else mock_pca
        mock_ram.get_resource_shares.return_value = {"resourceShares": [{"resourceShareArn": "arn:s"}]}
        mock_ram.list_resources.return_value = {"resources": [{"arn": "arn:p"}]}
        mock_pca.get_certificate_authority_certificate.return_value = {"Certificate": "CERT"}

        runpy.run_module("entrypoint", run_name="__main__")
        mock_execv.assert_called_once()