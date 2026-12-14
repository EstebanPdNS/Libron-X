# Encrypted resource catalogs on Catbox (LX3)

Libron-X 0.8 adds `LX3.` download codes. A code opens one encrypted catalog; the user then
ticks whole languages, a type within a language, or single resources, and only those (plus
the Strong-number companions they require) are downloaded, verified and installed.

## Publishing

```sh
python3 scripts/publish-catbox-catalog.py --library /path/to/Library --dry-run   # inspect
python3 scripts/publish-catbox-catalog.py --library /path/to/Library --title "Biblioteca Libron-X"
```

- Filters: `--language es --language pt`, `--type bible`, `--match REGEX`, `--exclude REGEX`, `--limit N`.
- `--userhash HASH` (or `CATBOX_USERHASH`) attaches uploads to a Catbox account so they can be
  deleted later. Anonymous Catbox uploads cannot be deleted.
- Parts default to 185 MiB (Catbox accepts up to 200 MB per file).
- Progress, per-resource keys and issued codes are kept in
  `~/Library/Application Support/Libron-X/Catbox` (mode 0700). A rerun skips every part
  that was already uploaded; republishing after adding resources uploads only the new ones
  and issues a new code.
- Only publish material you have the right to distribute. Anyone holding a code can decrypt
  its catalog and every resource listed in it.

## Format

| Item | Encoding |
| --- | --- |
| Code | `LX3.` + base64url(`0x03` ‖ catalog key (32 bytes) ‖ catalog URL ‖ first 4 bytes of SHA-256 of the preceding bytes) |
| Catalog | `LXC3` ‖ AES-256-GCM (nonce ‖ ciphertext ‖ tag), AAD `libron-x/lx3/catalog`, JSON schema 3 |
| Resource | zlib of each file, concatenated in catalog order, sealed in 4 MiB chunks with its own random key: nonce = 8-byte prefix ‖ u32be(index), AAD = `LX3C` ‖ u32be(index) ‖ u8(last) |
| Parts | The sealed stream split at fixed byte offsets; each part carries its size and SHA-256 |

Hosts only see ciphertext. The app checks every part's size and SHA-256, authenticates every
chunk (reordered, truncated or altered data is rejected), checks each file's SHA-256 and the
package's own manifest before an atomic move into the library. Verified parts stay in the
cache until their resource is installed, so a cancelled download resumes.

The Swift side lives in `Sources/MacRebuild/Features/Updates/ResourceCatalogV3.swift` and
`ResourceCatalogInstaller.swift`; `scripts/lx3-crypto.swift` produces byte-identical output for
the publisher. `ResourceCatalogV3Tests` covers multi-part installs, language-only selection,
tampering and dependencies; set `LX3_E2E_CODE` to run the live check against a published code.
