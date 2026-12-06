"""Public API 1 metadata and bounded PNG validation, independent of any server."""
from __future__ import annotations
import base64
import hashlib
import json
import re
import struct
import zlib
from typing import Any

MAX_ICON_BYTES = 32768
ICON_PATH = "assets/arcshelf-plugin-icon.png"
_PACKAGE_NAME = re.compile(r"[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,12}")

def canonical_json(value: object) -> bytes:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def public_host(host: str) -> bool:
    return bool(re.fullmatch(r"[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?\.[a-z]{2,24}", host)) and ".." not in host and not host.endswith((".local", ".internal", ".localhost"))


def validate_descriptor(value: Any) -> dict:
    from urllib.parse import urlsplit
    if not isinstance(value, dict) or len(canonical_json(value)) > 65536:
        raise ValueError("插件描述无效或过大")
    package = value.get("package_name", "")
    if (not isinstance(package, str) or not _PACKAGE_NAME.fullmatch(package) or
            package.startswith(("com.arcshelf.preview", "com.arcshelf.arcshelfapp")) or
            type(value.get("api_version")) is not int or value.get("api_version") != 1 or type(value.get("min_host_build")) is not int or value["min_host_build"] < 65 or
            not isinstance(value.get("name"), str) or not 1 <= len(value["name"].strip()) <= 80 or
            not isinstance(value.get("service"), str) or not value["service"].startswith(package + ".")):
        raise ValueError("插件包名、API 或主程序版本声明无效")
    for key, maximum in (("author", 100), ("description", 4000)):
        if not isinstance(value.get(key, ""), str) or len(value.get(key, "")) > maximum:
            raise ValueError("插件作者和简介必须是长度受限的文字")
    sources = value.get("sources")
    if not isinstance(sources, list) or not 1 <= len(sources) <= 16:
        raise ValueError("插件必须包含 1–16 个来源")
    seen = set()
    for source in sources:
        if not isinstance(source, dict):
            raise ValueError("来源声明无效")
        sid, hosts, caps = source.get("id", ""), source.get("allowed_hosts"), source.get("capabilities")
        if (set(source) - {"id", "name", "content_type", "base_url", "referer", "allowed_hosts", "capabilities", "discover_views"} or
                not isinstance(sid, str) or not re.fullmatch(r"[a-z][a-z0-9_-]{0,31}", sid) or sid in seen or
                source.get("content_type") not in {"comic", "novel"} or not isinstance(source.get("name"), str) or not 1 <= len(source["name"].strip()) <= 80 or
                not isinstance(hosts, list) or not 1 <= len(hosts) <= 32 or not all(isinstance(h, str) and public_host(h) for h in hosts) or
                not isinstance(caps, list) or not all(isinstance(c, str) for c in caps) or
                not {"work", "chapter"} <= set(caps) <= {"work", "chapter", "search", "discover"}):
            raise ValueError("插件来源声明不完整")
        seen.add(sid)
        for key in ("base_url", "referer"):
            raw = source.get(key, "")
            if key == "referer" and not raw:
                continue
            if not isinstance(raw, str):
                raise ValueError("插件网络地址无效")
            url = urlsplit(raw)
            if (url.scheme != "https" or not url.hostname or url.username or url.password or url.port not in (None, 443) or
                    not any(url.hostname == h or url.hostname.endswith("." + h) for h in hosts)):
                raise ValueError("插件仅支持声明主机的 HTTPS 地址")
        views = source.get("discover_views")
        if not isinstance(views, list) or len(views) > 16 or not all(isinstance(v, str) and re.fullmatch(r"[a-z0-9_-]{1,32}", v) for v in views):
            raise ValueError("插件发现页声明无效")
    # The metadata document itself never transports executable rules or secrets.
    if "icon" in value and value["icon"] != ICON_PATH:
        raise ValueError("插件图标必须使用约定的 APK 资源路径")
    allowed = {"api_version", "package_name", "name", "author", "description", "service", "min_host_build", "sources", "icon"}
    if set(value) - allowed:
        raise ValueError("插件描述包含未知字段")
    return value


def validate_plugin_icon(data: bytes) -> dict:
    """Bound PNG dimensions and decompression before distributing signed art."""
    if not 57 <= len(data) <= MAX_ICON_BYTES or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("插件图标必须是 32 KB 以内的 PNG")
    offset, compressed, header, ended = 8, bytearray(), None, False
    palette = False
    while offset + 12 <= len(data):
        length = struct.unpack_from(">I", data, offset)[0]
        kind = data[offset+4:offset+8]
        end = offset + 12 + length
        if end > len(data):
            raise ValueError("插件图标 PNG 不完整")
        body = data[offset+8:offset+8+length]
        if zlib.crc32(kind+body) & 0xffffffff != struct.unpack_from(">I",data,end-4)[0]:
            raise ValueError("插件图标 PNG 校验失败")
        if header is None:
            if kind != b"IHDR" or length != 13:
                raise ValueError("插件图标 PNG 缺少图像信息")
            header = struct.unpack(">IIBBBBB",body)
        elif kind == b"IHDR" or kind == b"acTL":
            raise ValueError("插件图标必须是单帧 PNG")
        if kind == b"PLTE":
            palette = 3 <= length <= 768 and length % 3 == 0
        elif kind == b"IDAT":
            compressed.extend(body)
        elif kind == b"IEND":
            ended = length == 0 and end == len(data)
            break
        offset = end
    if header is None:
        raise ValueError("插件图标缺少 PNG 头")
    width,height,depth,color,compression,filtering,interlace = header
    channels = {0:1,2:3,3:1,4:2,6:4}.get(color,0)
    if not (32 <= width <= 256 and 32 <= height <= 256 and depth == 8 and channels and
            compression == filtering == interlace == 0 and ended and compressed and (color != 3 or palette)):
        raise ValueError("插件图标需为 32–256 像素、8 位、非交错静态 PNG")
    row = 1 + width*channels
    decoder = zlib.decompressobj()
    try:
        raw = decoder.decompress(compressed,row*height+1)
    except zlib.error as exc:
        raise ValueError("插件图标 PNG 像素无效") from exc
    if len(raw) != row*height or not decoder.eof or decoder.unused_data or any(raw[i] > 4 for i in range(0,len(raw),row)):
        raise ValueError("插件图标 PNG 像素大小不匹配")
    return {"icon_base64":base64.b64encode(data).decode(),"icon_sha256":hashlib.sha256(data).hexdigest()}
