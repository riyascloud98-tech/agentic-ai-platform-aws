"""Where uploaded files live: S3 in AWS, a local folder on a laptop."""

from pathlib import Path

from django.conf import settings


def _s3():
    import boto3

    # No keys here: in ECS the task role signs requests.
    return boto3.client("s3", region_name=settings.AWS_REGION)


def put(key: str, data: bytes, content_type: str = "text/plain") -> None:
    if settings.S3_BUCKET:
        _s3().put_object(
            Bucket=settings.S3_BUCKET,
            Key=key,
            Body=data,
            ContentType=content_type,
            ServerSideEncryption="AES256",
        )
        return
    path = _local_path(key)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def get(key: str) -> bytes:
    if settings.S3_BUCKET:
        return _s3().get_object(Bucket=settings.S3_BUCKET, Key=key)["Body"].read()
    return _local_path(key).read_bytes()


def delete(key: str) -> None:
    if settings.S3_BUCKET:
        _s3().delete_object(Bucket=settings.S3_BUCKET, Key=key)
        return
    _local_path(key).unlink(missing_ok=True)


def _local_path(key: str) -> Path:
    root = Path(settings.MEDIA_ROOT).resolve()
    path = (root / key).resolve()
    if root not in path.parents:
        raise ValueError("storage key escapes the media folder")
    return path
