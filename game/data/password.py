"""Derive a local account verifier. The password arrives on stdin."""
import hashlib
import json
import sys


def main():
    salt = bytes.fromhex(sys.argv[1])
    password = json.loads(sys.stdin.readline()).encode("utf-8")
    iterations = int(sys.argv[2])
    digest = hashlib.pbkdf2_hmac("sha256", password, salt, iterations)
    print(digest.hex(), flush=True)


if __name__ == "__main__":
    main()
