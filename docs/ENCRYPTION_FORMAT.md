# Encrypted file format

Obscura writes the original file bytes as an AES-256-GCM payload. The path and extension stay outside the payload so the user can rename or move the file. The file header plus tag add 70 bytes.

| Offset | Bytes | Meaning |
| --- | --- | --- |
| 0 | 8 | ASCII `OBSCURA` followed by a zero byte |
| 8 | 1 | Format version 1 |
| 9 | 1 | Algorithm 1, AES-256-GCM |
| 10 | 32 | Random HKDF salt |
| 42 | 12 | Random GCM nonce |
| 54 | Variable | Ciphertext |
| End minus 16 | 16 | GCM authentication tag |

The media key comes from HKDF-SHA-256 using the folder key, the file salt and the UTF-8 info string `Obscura file key v1`. AES-GCM authenticates all 54 header bytes as associated data. Decryption returns bytes after tag verification. Version 1 processes at most 64 MiB of plaintext per file to bound buffering. A new format version would be needed for authenticated streaming.

SQLite key envelopes use a separate versioned format. `pw1:` denotes base64url data with a version byte, a KDF profile byte, a 32-byte random salt, a 12-byte random nonce, the encrypted 32-byte folder key and a 16-byte tag. The first 46 bytes are associated data. Version 1 profile 1 uses Argon2id version 19, 19 MiB memory, two passes and one lane. The fixed profile bounds resource use for untrusted envelopes. The defaults follow the [OWASP Password Storage Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html). A fresh salt and nonce are generated for every wrap.

`os:` identifies a randomly named credential in the OS store. Each new folder key is generated from the operating system random source. Password changes rewrap the key and preserve encrypted media bytes. The test suite includes the Argon2id vector from [RFC 9106 section 5.3](https://www.rfc-editor.org/rfc/rfc9106.html#section-5.3).
