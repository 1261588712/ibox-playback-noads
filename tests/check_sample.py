"""Offline validation only: python tests/check_sample.py path/to/sample.ipa"""
from pathlib import Path
import hashlib
import re
import struct
import sys
import zipfile

EXPECTED_HASH = '1b10b9d0547211a6d1fb57c7de469afbcdbca315e9edec12ba7ebd4cac5456fd'
EXPECTED_UUID = bytes.fromhex('c21202f0648d3227827f1cacb208cb6b')


def check(path):
    raw = Path(path).read_bytes()
    assert hashlib.sha256(raw).hexdigest() == EXPECTED_HASH, 'Different IPA'
    with zipfile.ZipFile(path) as z:
        data = z.read('Payload/Player.app/Player')
    assert data[:4] == bytes.fromhex('cffaedfe')
    assert struct.unpack_from('<I', data, 4)[0] == 0x100000c
    cursor = 32
    uuid = None
    for _ in range(struct.unpack_from('<I', data, 16)[0]):
        command, size = struct.unpack_from('<II', data, cursor)
        assert size >= 8
        if command == 0x1b:
            uuid = data[cursor + 8:cursor + 24]
        cursor += size
    assert uuid == EXPECTED_UUID
    source = Path(__file__).resolve().parents[1] / 'src' / 'SampleBytes.h'
    recorded = bytes(int(x, 16) for x in re.findall(r'0x([0-9a-f]{2})', source.read_text(encoding='utf-8')))
    assert len(recorded) == 100
    assert data[0x89c4:0x8a28] == recorded
    # Confirm the signature and positive-result fast path used by this build.
    assert b'i32@0:8@16@24\0' in data
    assert b'getKey1:now:\0' in data
    assert data[0xc09380:0xc09390] == bytes.fromhex('7f0200718d0300542000805221000014')
    print('PASS: exact IPA, Mach-O UUID, target bytes, selector, positive-result fast path')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python tests/check_sample.py sample.ipa')
    check(sys.argv[1])
