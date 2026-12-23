# -*- coding: utf-8 -*-
"""把 4K追剧 内置的 live_channels.json 转成 iOS 扩展 M3U 频道表。

过滤规则与 iDuanJu 的 M3UImport.swift 对齐：公网 http/https、任意合法端口、公网 IP 字面量、
无账号密码、无签名/凭证参数；内网/回环/CGNAT/保留 IP 与本地主机名仍被拦截。

输出两份：
  4K直播-iOS.m3u          全部频道（含 FLV，iOS 侧靠 libmpv/FFmpeg 内核播放）
  4K直播-iOS-HLS精简.m3u   只留 HLS / MP4，AVPlayer 原生内核即可播放
"""
import collections
import io
import ipaddress
import json
import re
from urllib.parse import unquote_plus, urlsplit

SRC = r"C:\Users\Administrator\Downloads\4K-Zhuiju-main\code\flutter_app\assets\live_channels.json"
OUT_FULL = r"C:\Users\Administrator\Downloads\4K-Zhuiju-main\4K直播-iOS.m3u"
OUT_HLS = r"C:\Users\Administrator\Downloads\4K-Zhuiju-main\4K直播-iOS-HLS精简.m3u"

SENSITIVE = re.compile(
    r"^(?:token|access[_-]?token|auth|auth_key|authorization|key|api[_-]?key|password|pass|"
    r"secret|sign|signature|sig|cookie|x-amz-.+|x-goog-.+)$",
    re.I,
)
DNS = re.compile(r"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$")
NUMERIC = re.compile(r"^(?:0x[0-9a-f]+|[0-9]+)$", re.I)

GROUP_ORDER = ["央卫视", "地方台", "港澳台", "影视", "其他", "一起看", "主播原创"]


def check(c, allow_flv):
    url = (c.get("url") or "").strip()
    kind = (c.get("kind") or "").upper()
    if kind == "FLV" and not allow_flv:
        return None, "FLV（本表只收 HLS/MP4）"
    if any(ch in url for ch in (" ", "\\", "|")):
        return None, "地址含空格/竖线"
    u = urlsplit(url)
    if u.scheme not in ("https", "http"):
        return None, "非 http(s)"
    if u.username or u.password:
        return None, "带账号密码"
    if u.port is not None and not (1 <= u.port <= 65535):
        return None, "端口无效"
    host = (u.hostname or "").lower()
    if not host or any(ord(ch) > 127 for ch in host) or host.endswith("."):
        return None, "主机名不规范"
    try:
        ip = ipaddress.ip_address(host)
        if not ip.is_global:
            return None, "内网/保留 IP"
    except ValueError:
        if all(NUMERIC.match(p) for p in host.split(".")):
            return None, "纯数字主机"
        if not DNS.match(host) or host == "localhost" or host.endswith((".local", ".localhost", ".internal")):
            return None, "主机名不规范/本地主机"
    pairs = [p for p in (u.query + "&" + u.fragment).split("&") if p]
    keys = [unquote_plus(p.split("=")[0]) for p in pairs]
    if any(SENSITIVE.match(k) for k in keys):
        return None, "带签名/凭证参数"
    return c, None


def esc(s):
    return (s or "").replace('"', "'").replace("\r", " ").replace("\n", " ").strip()


def encode_url(s):
    """Percent-encode non-ASCII UTF-8 bytes (Chinese paths/queries) so iOS URL(string:) accepts them."""
    return "".join(chr(b) if b < 0x80 else "%%%02X" % b for b in s.encode("utf-8"))


def build(data, allow_flv, out):
    ok, why, seen = [], collections.Counter(), set()
    for c in data:
        if not (c.get("name") or "").strip():
            why["没有频道名"] += 1
            continue
        good, reason = check(c, allow_flv)
        if not good:
            why[reason] += 1
            continue
        key = ((c.get("name") or "").strip(), c["url"].strip())
        if key in seen:
            why["重复"] += 1
            continue
        seen.add(key)
        ok.append(c)

    ok.sort(key=lambda c: (GROUP_ORDER.index(c.get("section")) if c.get("section") in GROUP_ORDER else 99,
                           c.get("name", "")))

    lines = ["#EXTM3U"]
    for c in ok:
        group = (c.get("section") or c.get("group") or "其他").strip()
        name = (c.get("name") or "").strip()
        logo = (c.get("logo") or "").strip()
        attrs = []
        if logo.startswith("https://"):
            attrs.append('tvg-logo="%s"' % esc(logo))
        if c.get("id"):
            attrs.append('tvg-id="%s"' % esc(c["id"]))
        attrs.append('group-title="%s"' % esc(group))
        lines.append("#EXTINF:-1 %s,%s" % (" ".join(attrs), esc(name).replace(",", "，")))
        ua = (c.get("ua") or "").strip()
        if ua:
            lines.append("#EXTVLCOPT:http-user-agent=%s" % esc(ua))
        lines.append(encode_url(c["url"].strip()))

    text = "\n".join(lines) + "\n"
    io.open(out, "w", encoding="utf-8", newline="\n").write(text)
    print(out)
    print("  kept", len(ok), "of", len(data), "| bytes", len(text.encode("utf-8")))
    for r, n in why.most_common():
        print("  skip", r, n)
    print("  groups", collections.Counter([c.get("section") or "?" for c in ok]).most_common())


def main():
    data = json.load(io.open(SRC, encoding="utf-8"))
    build(data, True, OUT_FULL)
    build(data, False, OUT_HLS)


if __name__ == "__main__":
    main()