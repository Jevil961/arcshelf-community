"""Build and verify an ArcShelf API 1 static APK repository.

The repository Ed25519 key is independent of Android author certificates and
the production server's update/catalog keys. This tool never reads server data.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import io
import json
import os
import re
import shutil
import time
import zipfile
from pathlib import Path
from urllib.parse import unquote, urlsplit

from repository_validation import public_host, validate_descriptor, validate_plugin_icon

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from cryptography.hazmat.primitives.serialization import Encoding, NoEncryption, PrivateFormat, PublicFormat

CONTEXT = b"ARCSHELF-APK-REPOSITORY-V1\0"
FIELDS = ("repository_version", "sequence", "host_package", "issued_at", "expires_at", "plugins")
HOSTS = ("com.arcshelf.community",)
MAX_JSON_BYTES = 2 * 1024 * 1024
MAX_APK_BYTES = 32 * 1024 * 1024
DIGEST = re.compile(r"[0-9a-f]{64}")
INDEX_FILES = {"com.arcshelf.community": "index.community.json"}


def _unique_pairs(pairs: list) -> dict:
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key: {key}")
        result[key] = value
    return result


def load_json(path: Path) -> dict:
    if path.stat().st_size > MAX_JSON_BYTES:
        raise ValueError("Repository JSON exceeds the host's 2 MiB limit")
    value = json.loads(path.read_text("utf-8-sig"), object_pairs_hook=_unique_pairs)
    if not isinstance(value, dict):
        raise ValueError("Expected a JSON object")
    return value


def https_url(value: object) -> bool:
    if not isinstance(value, str) or len(value) > 4096 or any(ord(c) < 33 for c in value):
        return False
    try:
        url = urlsplit(value)
        return (url.scheme == "https" and bool(url.hostname) and public_host(url.hostname)
                and not url.username and not url.password and url.port in (None, 443) and not url.fragment)
    except ValueError:
        return False


def validate_repository_descriptor(descriptor: dict, *, require_key: bool = True) -> None:
    allowed = {"repository_version", "name", "homepage", "key_id", "public_key", "indexes"}
    if (set(descriptor) - allowed or descriptor.get("repository_version") != 1 or type(descriptor["repository_version"]) is not int
            or not isinstance(descriptor.get("name"), str) or not 1 <= len(descriptor["name"].strip()) <= 80
            or not https_url(descriptor.get("homepage"))
            or not isinstance(descriptor.get("key_id"), str)
            or not re.fullmatch(r"[A-Za-z0-9._-]{1,64}", descriptor["key_id"])
            or not isinstance(descriptor.get("indexes"), dict) or not descriptor["indexes"]
            or not set(descriptor["indexes"]) <= set(HOSTS)
            or not all(https_url(url) for url in descriptor["indexes"].values())):
        raise ValueError("Invalid repository descriptor")
    if require_key or descriptor.get("public_key"):
        if len(base64.b64decode(descriptor.get("public_key", ""), validate=True)) != 32:
            raise ValueError("Invalid publisher public key")


def validate_entry(plugin: dict) -> None:
    if not isinstance(plugin, dict):
        raise ValueError("Invalid plugin entry")
    allowed = {"package_name", "version_code", "version_name", "signer_sha256", "apk_sha256", "apk_size",
               "download_url", "status", "descriptor", "icon_base64", "icon_sha256"}
    if set(plugin) - allowed:
        raise ValueError("Unknown plugin metadata field; do not distribute secrets or executable rules")
    descriptor = validate_descriptor(plugin.get("descriptor"))
    if (plugin.get("package_name") != descriptor["package_name"]
            or type(plugin.get("version_code")) is not int or plugin["version_code"] < 1
            or not isinstance(plugin.get("version_name"), str) or not 1 <= len(plugin["version_name"]) <= 100
            or not isinstance(plugin.get("signer_sha256"), str) or not DIGEST.fullmatch(plugin["signer_sha256"])
            or not isinstance(plugin.get("apk_sha256"), str) or not DIGEST.fullmatch(plugin["apk_sha256"])
            or type(plugin.get("apk_size")) is not int or not 1 <= plugin["apk_size"] <= MAX_APK_BYTES
            or not https_url(plugin.get("download_url")) or plugin.get("status") not in {"ready", "disabled", "revoked"}):
        raise ValueError("Invalid APK metadata")
    if "icon_base64" in plugin or "icon_sha256" in plugin:
        encoded = plugin.get("icon_base64")
        if not isinstance(encoded, str) or len(encoded) > 43692:
            raise ValueError("Invalid plugin icon")
        expected = validate_plugin_icon(base64.b64decode(encoded, validate=True))
        if expected != {k: plugin.get(k) for k in expected}:
            raise ValueError("Plugin icon hash mismatch")


def validate_index(index: dict, host: str, descriptor: dict, *, signed: bool = True) -> None:
    now = int(time.time())
    if (set(index) - set(FIELDS) - {"signature_alg", "key_id", "signature"}
            or index.get("repository_version") != 1 or type(index["repository_version"]) is not int
            or type(index.get("sequence")) is not int or index["sequence"] < 1
            or index.get("host_package") != host or index.get("key_id") != descriptor["key_id"]
            or index.get("signature_alg") != "ed25519"
            or type(index.get("issued_at")) is not int or type(index.get("expires_at")) is not int
            or not index["issued_at"] <= now + 300 or not now < index["expires_at"]
            or not 0 < index["expires_at"] - index["issued_at"] <= 90 * 86400
            or not isinstance(index.get("plugins"), list) or len(index["plugins"]) > 128):
        raise ValueError("Invalid, expired or unbound repository index")
    packages = set()
    for plugin in index["plugins"]:
        validate_entry(plugin)
        if plugin["package_name"] in packages:
            raise ValueError("Duplicate package")
        packages.add(plugin["package_name"])
    if len(canonical(index)) > MAX_JSON_BYTES:
        raise ValueError("Repository index too large")
    if signed:
        public = Ed25519PublicKey.from_public_bytes(base64.b64decode(descriptor["public_key"], validate=True))
        public.verify(base64.b64decode(index["signature"], validate=True), signing_bytes(index))


def artifact_name(url: str) -> str:
    filename = unquote(urlsplit(url).path.rsplit("/", 1)[-1])
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,179}\.apk", filename):
        raise ValueError("Unsafe APK attachment filename")
    return filename


def canonical(value: object) -> bytes:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def signing_bytes(index: dict) -> bytes:
    return CONTEXT + canonical({key: index[key] for key in FIELDS})


def verify_repository(directory: Path, *, require_assets: bool = False) -> dict:
    descriptor = load_json(directory / "repository.json")
    validate_repository_descriptor(descriptor)
    entries = []
    expires = []
    for host, url in descriptor["indexes"].items():
        index = load_json(directory / INDEX_FILES[host])
        validate_index(index, host, descriptor)
        expires.append(index["expires_at"])
        for plugin in index["plugins"]:
            artifact = directory / "release-assets" / artifact_name(plugin["download_url"])
            if artifact.exists():
                verify_artifact(artifact, plugin)
            elif require_assets and plugin["status"] == "ready":
                raise ValueError(f"Missing release artifact: {artifact.name}")
            entries.append(plugin["package_name"])
    return {"indexes": len(descriptor["indexes"]), "packages": sorted(set(entries)),
            "public_key_sha256": hashlib.sha256(base64.b64decode(descriptor["public_key"])).hexdigest(),
            "expires_at": min(expires)}


def verify_artifact(apk: Path, entry: dict) -> None:
    if not 1 <= apk.stat().st_size <= MAX_APK_BYTES:
        raise ValueError("APK size outside allowed limit")
    payload = apk.read_bytes()
    if len(payload) != entry["apk_size"] or hashlib.sha256(payload).hexdigest() != entry["apk_sha256"]:
        raise ValueError("APK size/hash mismatch")
    with zipfile.ZipFile(io.BytesIO(payload)) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)) or len(names) > 2048:
            raise ValueError("Duplicate or excessive APK entries")
        for item in archive.infolist():
            parts = item.filename.replace("\\", "/").split("/")
            if item.filename.startswith(("/", "\\")) or ".." in parts or item.flag_bits & 1:
                raise ValueError("Unsafe APK entry")
            if item.filename.startswith("lib/") and item.filename.endswith(".so"):
                raise ValueError("API 1 plugins must not include native libraries")
        descriptor_info = archive.getinfo("assets/arcshelf-plugin.json")
        if descriptor_info.file_size > 65536:
            raise ValueError("APK descriptor too large")
        descriptor = json.loads(archive.read(descriptor_info), object_pairs_hook=_unique_pairs)
        validate_descriptor(descriptor)
        if canonical(descriptor) != canonical(entry["descriptor"]):
            raise ValueError("APK descriptor differs from repository entry")
        if descriptor.get("icon"):
            icon_info = archive.getinfo(descriptor["icon"])
            if icon_info.file_size > 32768:
                raise ValueError("APK icon too large")
            expected = validate_plugin_icon(archive.read(icon_info))
            if any(entry.get(key) != value for key, value in expected.items()):
                raise ValueError("APK icon differs from repository entry")


def _private_key(args: argparse.Namespace) -> Ed25519PrivateKey:
    if args.key_dpapi:
        from windows_dpapi import protect, unprotect
        path = Path(args.key_dpapi).expanduser().resolve()
        if (path.is_relative_to(Path(__file__).resolve().parents[1])
                or path.is_relative_to(Path(args.directory).resolve())):
            raise ValueError("Publisher keys must stay outside the repository")
        magic = b"ARCSHELF-REPOSITORY-ED25519-DPAPI-V1\0"
        if path.exists():
            protected = path.read_bytes()
            if not protected.startswith(magic):
                raise ValueError("Unexpected protected-key format")
            return Ed25519PrivateKey.from_private_bytes(unprotect(protected[len(magic):]))
        if not args.create_key:
            raise ValueError("Publisher key missing; restore it instead of replacing the publisher")
        key = Ed25519PrivateKey.generate()
        path.parent.mkdir(parents=True, exist_ok=True)
        seed = key.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())
        with path.open("xb") as handle:
            handle.write(magic + protect(seed, description="ArcShelf APK repository publisher"))
        return key
    # CI receives this dedicated publisher seed through a protected Actions
    # secret. It must never receive Android app signing keys or server keys.
    seed = os.environ.get("ARCSHELF_REPOSITORY_SEED", "")
    if not seed:
        raise ValueError("Use --key-dpapi, or configure the dedicated repository publisher secret")
    return Ed25519PrivateKey.from_private_bytes(base64.b64decode(seed, validate=True))


def sign_repository(args: argparse.Namespace) -> dict:
    directory = Path(args.directory).resolve()
    key = _private_key(args)
    public = base64.b64encode(key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)).decode("ascii")
    descriptor_path = directory / "repository.json"
    descriptor = load_json(descriptor_path)
    validate_repository_descriptor(descriptor, require_key=False)
    existing = descriptor.get("public_key")
    if existing and existing != public:
        raise ValueError("Publisher key changed; do not rotate without a client trust migration")
    descriptor["public_key"] = public
    now = int(time.time())
    old_indexes = {host: load_json(directory / INDEX_FILES[host]) for host in descriptor["indexes"]}
    sequence = args.sequence if args.sequence is not None else max(now, max(v.get("sequence", 0) for v in old_indexes.values()) + 1)
    # Preflight both indexes before writing either file.
    results = []
    for host in descriptor["indexes"]:
        path = directory / INDEX_FILES[host]
        old = old_indexes[host]
        if sequence <= old.get("sequence", 0):
            raise ValueError("Repository sequence must increase")
        index = {"repository_version": 1, "sequence": sequence, "host_package": host,
                 "issued_at": now - 30, "expires_at": now + 89 * 86400,
                 "plugins": old.get("plugins", []), "signature_alg": "ed25519", "key_id": descriptor["key_id"]}
        validate_index(index, host, descriptor, signed=False)
        index["signature"] = base64.b64encode(key.sign(signing_bytes(index))).decode("ascii")
        if len(json.dumps(index, ensure_ascii=False, indent=2).encode("utf-8")) + 1 > MAX_JSON_BYTES:
            raise ValueError("Formatted index exceeds the host's JSON limit")
        results.append((path, index))
    for path, index in results:
        path.write_text(json.dumps(index, ensure_ascii=False, indent=2) + "\n", "utf-8")
    descriptor_path.write_text(json.dumps(descriptor, ensure_ascii=False, indent=2) + "\n", "utf-8")
    return verify_repository(directory)


def apk_entry(apk: Path, proof: Path, url: str) -> dict:
    record = load_json(proof)
    if set(record.get("api_ranges", [])) != {"24-27", "28-32", "33-36"}:
        raise ValueError("Verification record must cover all three Android API ranges")
    if not 1 <= apk.stat().st_size <= MAX_APK_BYTES:
        raise ValueError("APK size outside allowed limit")
    payload = apk.read_bytes()
    if len(payload) != record["apk_size"] or hashlib.sha256(payload).hexdigest() != record["apk_sha256"]:
        raise ValueError("Signed APK differs from its verification record")
    with zipfile.ZipFile(io.BytesIO(payload)) as package:
        info = package.getinfo("assets/arcshelf-plugin.json")
        if info.file_size > 65536:
            raise ValueError("APK descriptor too large")
        descriptor = json.loads(package.read(info), object_pairs_hook=_unique_pairs)
        icon = None
        if descriptor.get("icon"):
            info = package.getinfo("assets/arcshelf-plugin-icon.png")
            if info.file_size > 32768:
                raise ValueError("APK icon too large")
            icon = package.read(info)
    if descriptor["package_name"] != record["package_name"] or descriptor["api_version"] != 1:
        raise ValueError("APK descriptor mismatch")
    entry = {**{k: record[k] for k in ("package_name", "version_code", "version_name", "signer_sha256", "apk_sha256", "apk_size")},
            "download_url": url, "status": "ready", "descriptor": descriptor,
            **(validate_plugin_icon(icon) if icon is not None else {})}
    validate_entry(entry)
    verify_artifact(apk, entry)
    return entry


def stage_apk(args: argparse.Namespace) -> dict:
    directory = Path(args.directory).resolve()
    verify_repository(directory)
    apk, proof = Path(args.apk), Path(args.proof)
    entry = apk_entry(apk, proof, args.download_url)
    filename = artifact_name(args.download_url)
    if apk.name != filename:
        raise ValueError("Download attachment name must match the APK filename")
    descriptor = load_json(directory / "repository.json")
    pending = []
    for host in descriptor["indexes"]:
        path = directory / INDEX_FILES[host]
        index = load_json(path)
        old = next((p for p in index["plugins"] if p["package_name"] == entry["package_name"]), None)
        if old and (old["signer_sha256"] != entry["signer_sha256"] or old["version_code"] >= entry["version_code"]):
            raise ValueError("Update must preserve the author certificate and increase version_code")
        index["plugins"] = [p for p in index["plugins"] if p["package_name"] != entry["package_name"]] + [entry]
        validate_index(index, host, descriptor, signed=False)
        pending.append((path, index))
    target = directory / "release-assets" / filename
    target.parent.mkdir(exist_ok=True)
    if target.exists():
        verify_artifact(target, entry)
    else:
        with apk.open("rb") as source, target.open("xb") as output:
            shutil.copyfileobj(source, output)
    for path, index in pending:
        path.write_text(json.dumps(index, ensure_ascii=False, indent=2) + "\n", "utf-8")
    return {"package": entry["package_name"], "version_code": entry["version_code"], "status": "staged; sign both indexes before publishing"}


def set_status(args: argparse.Namespace) -> dict:
    directory = Path(args.directory).resolve()
    verify_repository(directory)
    descriptor = load_json(directory / "repository.json")
    pending = []
    for host in descriptor["indexes"]:
        path = directory / INDEX_FILES[host]
        index = load_json(path)
        plugin = next((p for p in index["plugins"] if p["package_name"] == args.package), None)
        if plugin is None:
            raise ValueError("Package is not present in every repository index")
        plugin["status"] = args.status
        pending.append((path, index))
    for path, index in pending:
        path.write_text(json.dumps(index, ensure_ascii=False, indent=2) + "\n", "utf-8")
    return {"package": args.package, "status": "staged; sign both indexes before publishing"}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("sign", "verify", "stage", "status"))
    parser.add_argument("directory")
    parser.add_argument("--key-dpapi")
    parser.add_argument("--create-key", action="store_true")
    parser.add_argument("--sequence", type=int)
    parser.add_argument("--require-assets", action="store_true")
    parser.add_argument("--apk")
    parser.add_argument("--proof")
    parser.add_argument("--download-url")
    parser.add_argument("--package")
    parser.add_argument("--status", choices=("ready", "disabled", "revoked"))
    args = parser.parse_args()
    if args.command == "stage" and not all((args.apk, args.proof, args.download_url)):
        parser.error("stage requires --apk, --proof and --download-url")
    if args.command == "status" and not all((args.package, args.status)):
        parser.error("status requires --package and --status")
    if args.command == "sign":
        result = sign_repository(args)
    elif args.command == "stage":
        result = stage_apk(args)
    elif args.command == "status":
        result = set_status(args)
    else:
        result = verify_repository(Path(args.directory), require_assets=args.require_assets)
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
