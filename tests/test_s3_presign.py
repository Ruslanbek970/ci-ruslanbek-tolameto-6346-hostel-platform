"""Presigned URLs against a mocked S3 (moto): the URL is signed with SigV4 and expires."""

import boto3
import pytest
from fastapi.testclient import TestClient

moto = pytest.importorskip("moto")


@pytest.fixture
def s3_client(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "us-east-1")
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "testing")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "testing")
    with moto.mock_aws():
        boto3.client("s3").create_bucket(Bucket="ci-test-files")
        monkeypatch.setenv("SECRET_KEY", "x" * 40)
        monkeypatch.setenv("DB_URL", "sqlite://")
        monkeypatch.setenv("STORAGE_BACKEND", "s3")
        monkeypatch.setenv("BUCKET", "ci-test-files")
        monkeypatch.setenv("PRESIGN_TTL_SECONDS", "60")
        from app.main import create_app

        with TestClient(create_app()) as c:
            yield c


def test_presigned_url(s3_client):
    item_id = s3_client.post("/api/items", json={"title": "Guest A. Room 12"}).json()["id"]
    s3_client.post(f"/api/items/{item_id}/attachment", files={"file": ("passport.txt", b"scan", "text/plain")})
    body = s3_client.get(f"/api/items/{item_id}/attachment/url").json()
    assert body["expires_in"] == 60
    assert "X-Amz-Signature=" in body["url"] and "X-Amz-Expires=60" in body["url"]
