#!/usr/bin/env python3
"""Windows 실행 파일(PE)의 Authenticode 서명을 가볍게 확인해요. 받은 넥슨·WebView2 파일이 깨지거나 바뀌었는지 보는 용도예요.

  pe_sigcheck.py <파일> <서명한 곳 이름의 일부>...

확인하는 것:
  1. 서명이 붙어 있는지
  2. 파일 내용의 Authenticode 해시(SHA-256 또는 SHA-1)가 서명 안에 적힌 값과 같은지 (파일이 깨지거나 고쳐졌는지)
  3. 서명 안 인증서의 조직 이름(O=)에 주어진 이름 중 하나가 들어 있는지 (다른 곳이 서명한 파일인지)

서명의 암호 검증(인증서 체인, 폐기 목록, 서명 값)은 하지 않아요. macOS에 들어 있는 openssl(LibreSSL)과
security cms가 Authenticode 서명을 풀지 못해요 (2026-12-10 확인). 그래서 깨진 파일이나 다른 곳이 서명한 파일은
잡지만, 마음먹고 꾸민 파일까지 막지는 못해요. 결과는 "경고"로만 써요.
출력: 첫 줄은 ok / warn / unsigned, 다음 줄부터 까닭. 종료 코드는 ok 0, warn 1, unsigned 2, 파일 문제 3.
"""
import hashlib
import struct
import sys


def read_pe(data):
    if data[:2] != b"MZ":
        raise ValueError("PE 파일이 아니에요")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("PE 머리말이 없어요")
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    if magic == 0x10B:
        dd = opt + 96
    elif magic == 0x20B:
        dd = opt + 112
    else:
        raise ValueError("알 수 없는 PE 형식이에요")
    checksum = opt + 64
    secdir = dd + 4 * 8
    off, size = struct.unpack_from("<II", data, secdir)
    return checksum, secdir, off, size


def authenticode_digests(data, checksum, secdir, off, size):
    end = off + size if off else len(data)
    parts = [data[:checksum], data[checksum + 4:secdir], data[secdir + 8:off or len(data)], data[end:]]
    out = {}
    for name in ("sha256", "sha1"):
        h = hashlib.new(name)
        for p in parts:
            h.update(p)
        out[name] = h.digest()
    return out


def orgs(blob):
    """인증서들의 organizationName(2.5.4.10) 값을 모아요."""
    found, i, oid = [], 0, b"\x06\x03\x55\x04\x0a"
    while True:
        i = blob.find(oid, i)
        if i < 0:
            return found
        j = i + len(oid)
        if j + 2 <= len(blob) and blob[j] in (0x0C, 0x13, 0x14, 0x16, 0x1E):
            n = blob[j + 1]
            if n < 0x80:
                raw = blob[j + 2:j + 2 + n]
                found.append(raw.decode("utf-16-be" if blob[j] == 0x1E else "utf-8", "replace"))
        i = j


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 3
    path, want = sys.argv[1], sys.argv[2:]
    try:
        with open(path, "rb") as f:
            data = f.read()
        checksum, secdir, off, size = read_pe(data)
    except (OSError, ValueError, struct.error) as e:
        print("warn")
        print(f"파일을 읽지 못했어요: {e}")
        return 3
    if not off or not size or off + size > len(data):
        print("unsigned")
        print("서명이 없어요")
        return 2
    # WIN_CERTIFICATE: dwLength, wRevision, wCertificateType, bCertificate
    length, _rev, ctype = struct.unpack_from("<IHH", data, off)
    pkcs7 = data[off + 8:off + min(length, size)]
    reasons = []
    if ctype != 2:
        reasons.append(f"서명 형식이 PKCS#7이 아니에요 ({ctype})")
    dig = authenticode_digests(data, checksum, secdir, off, size)
    if not any(d in pkcs7 for d in dig.values()):
        reasons.append("파일 내용이 서명할 때와 달라요 (Authenticode 해시가 안 맞아요)")
    names = orgs(pkcs7)
    if not any(w.lower() in n.lower() for n in names for w in want):
        reasons.append("서명한 곳이 예상과 달라요: " + (", ".join(sorted(set(names))) or "조직 이름 없음"))
    if reasons:
        print("warn")
        print("\n".join(reasons))
        return 1
    signer = next((n for n in names for w in want if w.lower() in n.lower()), "")
    print("ok")
    print(f"서명: {signer}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
