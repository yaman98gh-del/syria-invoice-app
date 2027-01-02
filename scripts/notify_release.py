import base64
import datetime
import json
import os
import re
import subprocess
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path
from urllib.error import HTTPError


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def load_service_account(raw: str) -> dict:
    s = raw.strip()
    if s.startswith("{"):
        return json.loads(s)
    b64 = re.sub(r"\s+", "", s).replace("-", "+").replace("_", "/")
    b64 += "=" * (-len(b64) % 4)
    return json.loads(base64.b64decode(b64).decode("utf-8"))


def main() -> None:
    project_id = os.environ.get("FIREBASE_PROJECT_ID", "").strip()
    sa_raw = os.environ.get("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()
    if not project_id or not sa_raw:
        print("::warning::Skipping Firestore release update & FCM push")
        return

    sa = load_service_account(sa_raw)
    sa_project = sa.get("project_id", "").strip()
    if sa_project and sa_project != project_id:
        raise RuntimeError(f"project_id mismatch: secret={project_id} vs sa={sa_project}")

    private_key = sa["private_key"].replace("\\n", "\n")
    if "BEGIN PRIVATE KEY" not in private_key:
        raise RuntimeError("Invalid private_key format")

    token_uri = (sa.get("token_uri") or "https://oauth2.googleapis.com/token").strip()
    repo_slug = os.environ["REPO_SLUG"].strip()
    sha_short = os.environ["SHA_SHORT"][:7]

    pubspec = Path("pubspec.yaml").read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([^\s]+)", pubspec, re.M)
    raw_ver = m.group(1) if m else "1.0.0+1"
    version_name, _, build_num = raw_ver.partition("+")
    version_code = int(build_num) if build_num.isdigit() else 1
    apk_url = f"https://github.com/{repo_slug}/releases/download/latest/app-release.apk"

    now = int(datetime.datetime.now(datetime.timezone.utc).timestamp())
    header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
    payload = b64url(
        json.dumps(
            {
                "iss": sa["client_email"],
                "scope": "https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging",
                "aud": token_uri,
                "iat": now - 60,
                "exp": now + 3600,
            },
            separators=(",", ":"),
        ).encode()
    )
    signing_input = f"{header}.{payload}".encode()

    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding

        key = serialization.load_pem_private_key(private_key.encode(), password=None)
        sig = b64url(key.sign(signing_input, padding.PKCS1v15(), hashes.SHA256()))
    except ImportError:
        key_path = ""
        in_path = ""
        out_path = ""
        try:
            with tempfile.NamedTemporaryFile("w", delete=False) as kf:
                kf.write(private_key)
                key_path = kf.name
            with tempfile.NamedTemporaryFile("w", delete=False) as inf:
                inf.write(signing_input.decode())
                in_path = inf.name
            with tempfile.NamedTemporaryFile("w", delete=False) as outf:
                out_path = outf.name

            subprocess.run(
                ["openssl", "dgst", "-sha256", "-sign", key_path, "-out", out_path, in_path],
                check=True,
            )
            sig = b64url(Path(out_path).read_bytes())
        finally:
            for p in (key_path, in_path, out_path):
                if p:
                    try:
                        Path(p).unlink(missing_ok=True)
                    except OSError:
                        pass

    jwt_token = f"{header}.{payload}.{sig}"
    form_data = urllib.parse.urlencode(
        {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": jwt_token,
        }
    ).encode("utf-8")

    token_req = urllib.request.Request(
        token_uri,
        data=form_data,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(token_req, timeout=30) as resp:
            access_token = json.loads(resp.read().decode("utf-8"))["access_token"]
    except HTTPError as e:
        err_text = e.read().decode("utf-8", errors="replace")
        print(f"OAuth token error ({e.code}) for {sa.get('client_email')}: {err_text}")
        raise

    doc_name = f"projects/{project_id}/databases/(default)/documents/app_config/release"
    fields_dict = {
        "versionCode": {"integerValue": str(version_code)},
        "versionName": {"stringValue": version_name},
        "apkUrl": {"stringValue": apk_url},
        "forceUpdate": {"booleanValue": False},
        "commit": {"stringValue": sha_short},
        "updatedAt": {
            "timestampValue": datetime.datetime.now(datetime.timezone.utc).strftime(
                "%Y-%m-%dT%H:%M:%SZ"
            )
        },
    }

    commit_url = (
        f"https://firestore.googleapis.com/v1/projects/{project_id}/databases/(default)/documents:commit"
    )
    commit_req = urllib.request.Request(
        commit_url,
        data=json.dumps({"writes": [{"update": {"name": doc_name, "fields": fields_dict}}]}).encode("utf-8"),
        headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(commit_req, timeout=30) as resp:
            print("Firestore committed:", resp.status)
    except HTTPError as e:
        err_text = e.read().decode("utf-8", errors="replace")
        print(f"Firestore error ({e.code}): {err_text}")
        raise

    fcm_url = f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
    title_text = "\u062a\u062d\u062f\u064a\u062b \u062c\u062f\u064a\u062f \u0644\u062a\u0637\u0628\u064a\u0642 \u062a\u064a\u0645"
    body_text = (
        f"\u0627\u0644\u0625\u0635\u062f\u0627\u0631 {version_name} ({version_code}) "
        "\u0645\u062a\u0627\u062d \u0627\u0644\u0622\u0646 \u0644\u0644\u062a\u062d\u0645\u064a\u0644."
    )
    fcm_req = urllib.request.Request(
        fcm_url,
        data=json.dumps(
            {
                "message": {
                    "topic": "app_updates",
                    "notification": {"title": title_text, "body": body_text},
                    "data": {
                        "versionCode": str(version_code),
                        "versionName": version_name,
                        "apkUrl": apk_url,
                    },
                    "android": {
                        "priority": "high",
                        "notification": {"channel_id": "app_updates"},
                    },
                }
            }
        ).encode("utf-8"),
        headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(fcm_req, timeout=30) as resp:
            print("FCM sent:", resp.status)
    except HTTPError as e:
        err_text = e.read().decode("utf-8", errors="replace")
        print(f"FCM error ({e.code}): {err_text}")
        raise


if __name__ == "__main__":
    main()
