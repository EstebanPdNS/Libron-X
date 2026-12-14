#!/usr/bin/env python3
"""Publish an encrypted Libron-X resource catalog on Catbox and print its LX3 download code.

Each .libron package becomes one stream of zlib-compressed files, encrypted with its own
random AES-256-GCM key in authenticated 4 MiB chunks and split into parts below Catbox's
200 MB limit. The catalog (titles, languages, types, per-file hashes, part URLs and the
per-resource keys) is encrypted with a fresh catalog key. The download code carries that
key and the catalog address, so Catbox only ever stores ciphertext and nothing can be
opened without the code. Libron-X groups the catalog by language and type and installs
only what the user ticks.

Uploads are resumable: progress is stored in --state after every part, so an interrupted
run continues where it stopped and unchanged resources are never uploaded twice.

Examples:
  publish-catbox-catalog.py --library ~/Libron-X/Library --dry-run
  publish-catbox-catalog.py --library ~/Libron-X/Library --title "Biblioteca Libron-X"
  publish-catbox-catalog.py --library … --language es --language pt --type bible
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request
import zlib
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
CATBOX_API = 'https://catbox.moe/user/api.php'
TYPES = {
    'Biblia': 'bible', 'Comentario bíblico': 'commentary', 'Diccionario o enciclopedia': 'dictionary',
    'Léxico': 'lexicon', 'Concordancia': 'concordance', 'Gramática': 'grammar', 'Atlas': 'atlas',
    'Devocional': 'devotional', 'Sermonario o bosquejos': 'sermons', 'Manual o curso': 'course',
    'Monografía': 'monograph',
}
MODERN = ['es', 'en', 'pt', 'fr', 'de', 'it', 'nl', 'ru', 'zh', 'ko', 'ja', 'ar', 'id', 'hi', 'bn', 'ur']


def log(message):
    print(message, flush=True)


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def write_json(path, value, private=True):
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(value, ensure_ascii=False, indent=1, sort_keys=True))
    if private:
        os.chmod(tmp, 0o600)
    os.replace(tmp, path)


def crypto_tool(state_dir):
    """Compile the CryptoKit helper once per source revision."""
    source = SCRIPT_DIR / 'lx3-crypto.swift'
    revision = hashlib.sha256(source.read_bytes()).hexdigest()[:16]
    binary = state_dir / 'bin' / f'lx3-crypto-{revision}'
    if not binary.exists():
        binary.parent.mkdir(parents=True, exist_ok=True)
        log('Compiling lx3-crypto…')
        subprocess.run(['swiftc', '-O', str(source), '-o', str(binary)], check=True)
    return binary


def run_crypto(tool, command, *paths, key, nonce=None, chunk=None):
    environment = dict(os.environ, LX3_KEY=key)
    if nonce:
        environment.update(LX3_NONCE=nonce, LX3_CHUNK=str(chunk))
    result = subprocess.run([str(tool), command, *map(str, paths)], env=environment, check=True,
                            capture_output=True, text=True)
    return result.stdout.strip()


def language_of(codes):
    normalized = []
    for code in codes or []:
        primary = code.split('-')[0].lower()
        if primary and primary != 'x' and primary not in normalized:
            normalized.append(primary)
    primary = next((c for c in normalized if c in MODERN), normalized[0] if normalized else 'und')
    return primary, normalized or ['und']


def package_files(package):
    files = []
    for path in sorted(package.rglob('*')):
        if path.is_symlink():
            raise ValueError(f'Symbolic link in {package.name}: {path}')
        if path.is_file() and not path.name.startswith('._') and path.name != '.DS_Store':
            files.append(path)
    if not any(f.relative_to(package).as_posix() == 'manifest.json' for f in files):
        raise ValueError(f'{package.name} has no manifest.json')
    return files


def portable_manifest(package):
    """Strong-number companions are referenced by package name, not by the publisher's path."""
    raw = (package / 'manifest.json').read_bytes()
    manifest = json.loads(raw)
    changed = False
    for evidence in manifest.get('metadata', {}).get('evidence', []):
        if evidence.get('field') == 'strongVariantPackage' and evidence.get('value', '').startswith('/'):
            evidence['value'] = Path(evidence['value']).name
            changed = True
    if not changed:
        return raw, None
    return json.dumps(manifest, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode(), hashlib.sha256(raw).hexdigest()


class Catbox:
    def __init__(self, userhash, dry_run):
        self.userhash, self.dry_run = userhash, dry_run

    def upload(self, path, attempts=5):
        if self.dry_run:
            return None
        for attempt in range(1, attempts + 1):
            command = ['curl', '-sS', '--fail-with-body', '--speed-limit', '2048', '--speed-time', '120',
                       '-F', 'reqtype=fileupload', '-F', f'fileToUpload=@{path}']
            if self.userhash:
                command[-2:-2] = ['--form-string', f'userhash={self.userhash}']
            command.append(CATBOX_API)
            result = subprocess.run(command, capture_output=True, text=True)
            url = result.stdout.strip()
            if result.returncode == 0 and re.fullmatch(r'https://files\.catbox\.moe/[A-Za-z0-9]+\.[A-Za-z0-9]+', url):
                if self.verify(url, path.stat().st_size):
                    return url
                log(f'    Uploaded size mismatch for {url}; retrying')
            else:
                log(f'    Upload attempt {attempt} failed: {(result.stderr or url)[:200]}')
            time.sleep(min(60, 5 * attempt))
        raise RuntimeError(f'Catbox upload failed: {path.name}')

    @staticmethod
    def verify(url, size):
        # Catbox answers HEAD with Content-Length: 0, so ask for one byte and read the total.
        try:
            request = urllib.request.Request(url, headers={'User-Agent': 'Libron-X-Publisher', 'Range': 'bytes=0-0'})
            with urllib.request.urlopen(request, timeout=60) as response:
                total = (response.headers.get('Content-Range') or '').rpartition('/')[2]
                return not total.isdigit() or int(total) == size
        except Exception as error:  # A verification hiccup must not discard a finished upload.
            log(f'    Could not verify {url} ({error}); keeping it')
            return True


def build_object(files, tool, work, chunk, part_bytes):
    """Pack, encrypt and split; returns the archive record with local part paths."""
    key, nonce = secrets.token_hex(32), secrets.token_hex(8)
    packed_path, sealed_path = work / 'packed.bin', work / 'sealed.bin'
    records = []
    with open(packed_path, 'wb') as packed:
        for relative, data in files:
            compressed = zlib.compress(data, 6)
            packed.write(compressed)
            records.append({'path': relative, 'sha256': hashlib.sha256(data).hexdigest(),
                            'bytes': len(data), 'packedBytes': len(compressed)})
    packed_bytes = packed_path.stat().st_size
    run_crypto(tool, 'seal-stream', packed_path, sealed_path, key=key, nonce=nonce, chunk=chunk)
    # Round-trip before anything leaves the machine.
    check = work / 'check.bin'
    run_crypto(tool, 'open-stream', sealed_path, check, key=key, nonce=nonce, chunk=chunk)
    if sha256_file(check) != sha256_file(packed_path):
        raise RuntimeError('Encrypted stream failed its round-trip check')
    check.unlink(); packed_path.unlink()
    encrypted_bytes = sealed_path.stat().st_size
    if encrypted_bytes != packed_bytes + 16 * ((packed_bytes + chunk - 1) // chunk):
        raise RuntimeError('Unexpected encrypted size')
    parts = []
    with open(sealed_path, 'rb') as sealed:
        index = 0
        while True:
            block = sealed.read(part_bytes)
            if not block:
                break
            part = work / f'part-{index:04d}.lxp'
            part.write_bytes(block)
            parts.append({'path': str(part), 'bytes': len(block), 'sha256': hashlib.sha256(block).hexdigest()})
            index += 1
    archive = {'key': key, 'nonce': nonce, 'chunkBytes': chunk, 'packedBytes': packed_bytes,
               'encryptedBytes': encrypted_bytes, 'sha256': sha256_file(sealed_path), 'parts': parts}
    sealed_path.unlink()
    return archive, records


def publish_object(identity, files, state, state_path, tool, catbox, args, label):
    """Reuse an uploaded object or create, upload and record a new one."""
    objects = state.setdefault('objects', {})
    cached = objects.get(identity)
    if cached and all(p.get('url') for p in cached['archive']['parts']):
        return cached
    with tempfile.TemporaryDirectory(dir=state_path.parent / 'work') as directory:
        archive, records = build_object(files, tool, Path(directory), args.chunk_bytes, args.part_bytes)
        total = len(archive['parts'])
        for number, part in enumerate(archive['parts'], 1):
            size = part['bytes'] / 1_048_576
            log(f'    ↑ part {number}/{total} ({size:.1f} MiB) {label}')
            part['url'] = catbox.upload(Path(part.pop('path')))
        entry = {'archive': archive, 'files': records}
        if not catbox.dry_run:
            objects[identity] = entry
            write_json(state_path, state)
        return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--library', type=Path, required=True, help='Folder with catalog.json and .libron packages')
    parser.add_argument('--title', default='Biblioteca Libron-X')
    parser.add_argument('--id', default='libron-x-library')
    parser.add_argument('--state', type=Path, default=Path.home() / 'Library/Application Support/Libron-X/Catbox',
                        help='Private folder for keys, upload progress and issued codes')
    parser.add_argument('--language', action='append', default=[], help='Only these primary languages (repeatable)')
    parser.add_argument('--type', action='append', default=[], help='Only these types: ' + ', '.join(sorted(set(TYPES.values()) | {'other'})))
    parser.add_argument('--match', help='Only titles matching this regular expression')
    parser.add_argument('--exclude', help='Skip titles matching this regular expression')
    parser.add_argument('--limit', type=int, help='Publish at most this many visible resources (testing)')
    parser.add_argument('--no-fonts', action='store_true', help='Do not include Setup/Fonts')
    parser.add_argument('--part-mib', type=float, default=185, help='Maximum part size in MiB (Catbox allows 200 MB)')
    parser.add_argument('--chunk-kib', type=int, default=4096, help='Authenticated chunk size in KiB')
    parser.add_argument('--userhash', default=os.environ.get('CATBOX_USERHASH'),
                        help='Catbox account hash, so uploads can later be deleted from that account')
    parser.add_argument('--dry-run', action='store_true', help='Package and encrypt, but do not upload anything')
    args = parser.parse_args()
    args.part_bytes = int(args.part_mib * 1_048_576)
    args.chunk_bytes = args.chunk_kib * 1024
    if not 1_048_576 <= args.part_bytes <= 199_000_000:
        parser.error('--part-mib must keep parts between 1 MiB and 199 MB')
    if not 65_536 <= args.chunk_bytes <= 67_108_864:
        parser.error('--chunk-kib must be between 64 and 65536')

    os.umask(0o077)
    state_dir = args.state.expanduser()
    (state_dir / 'work').mkdir(parents=True, exist_ok=True)
    state_path = state_dir / 'objects.json'
    state = json.loads(state_path.read_text()) if state_path.exists() else {'objects': {}}
    tool = crypto_tool(state_dir)
    catbox = Catbox(args.userhash, args.dry_run)

    library = args.library.expanduser().resolve()
    resources = json.loads((library / 'catalog.json').read_text())['resources']
    by_package = {}
    for resource in resources:
        name = Path(urllib.parse.unquote(urllib.parse.urlparse(resource['packageLocation']).path.rstrip('/'))).name
        package = library / name
        if package.is_dir():
            by_package[name] = (resource, package)
        else:
            log(f'! Missing package, skipped: {name}')

    # Strong-number companions are installed with, and hidden behind, the resource that uses them.
    requires, dependencies = {}, set()
    for name, (resource, package) in by_package.items():
        for evidence in resource.get('libron', {}).get('evidence', []):
            if evidence.get('field') == 'strongVariantPackage':
                target = Path(evidence['value']).name
                if target in by_package:
                    requires.setdefault(resource['id'], []).append(by_package[target][0]['id'])
                    dependencies.add(by_package[target][0]['id'])

    def describe(resource):
        meta = resource.get('libron', {})
        language, languages = language_of(meta.get('languages') or resource.get('languages'))
        kind = TYPES.get(meta.get('resourceType'), 'other')
        authors = meta.get('authors') or []
        author = authors[0] if authors and isinstance(authors[0], str) else (authors[0].get('name') if authors and isinstance(authors[0], dict) else None)
        return language, languages, kind, author

    selected = []
    for name, (resource, package) in sorted(by_package.items(), key=lambda item: item[1][0]['title'].lower()):
        if resource['id'] in dependencies:
            continue
        language, _, kind, _ = describe(resource)
        if args.language and language not in args.language:
            continue
        if args.type and kind not in args.type:
            continue
        if args.match and not re.search(args.match, resource['title'], re.I):
            continue
        if args.exclude and re.search(args.exclude, resource['title'], re.I):
            continue
        selected.append(name)
    if args.limit:
        selected = selected[:args.limit]
    ids = {by_package[n][0]['id']: n for n in by_package}
    queue, seen = [], set()

    def visit(name):
        resource = by_package[name][0]
        if resource['id'] in seen:
            return
        seen.add(resource['id'])
        for dependency in requires.get(resource['id'], []):
            visit(ids[dependency])
        queue.append(name)

    for name in selected:
        visit(name)
    if not queue:
        sys.exit('No resources match the requested filters.')
    log(f'{len(selected)} resources selected ({len(queue) - len(selected)} required companions).')

    entries, packaged_bytes = [], 0
    for number, name in enumerate(queue, 1):
        resource, package = by_package[name]
        language, languages, kind, author = describe(resource)
        manifest, original_manifest_sha = portable_manifest(package)
        files = []
        for path in package_files(package):
            relative = path.relative_to(package).as_posix()
            files.append((relative, manifest if relative == 'manifest.json' else path.read_bytes()))
        tree = hashlib.sha256(f'lx3:{args.chunk_bytes}:{args.part_bytes}\0'.encode())
        for relative, data in files:
            tree.update(relative.encode() + b'\0' + hashlib.sha256(data).digest())
        identity = tree.hexdigest()
        log(f'[{number}/{len(queue)}] {resource["title"]} · {language} · {kind}')
        stored = publish_object(identity, files, state, state_path, tool, catbox, args, f'· {resource["title"][:60]}')
        del files
        entry = {
            'id': resource['id'], 'title': resource['title'], 'packageName': name, 'type': kind,
            'language': language, 'languages': languages, 'hidden': resource['id'] in dependencies,
            'files': stored['files'], 'archive': stored['archive'],
        }
        if requires.get(resource['id']):
            entry['requires'] = requires[resource['id']]
        if author:
            entry['author'] = author
        if original_manifest_sha:
            entry['originalManifestSHA'] = original_manifest_sha
        entries.append(entry)
        packaged_bytes += stored['archive']['encryptedBytes']

    support = []
    fonts = library / 'Setup' / 'Fonts'
    if not args.no_fonts and fonts.is_dir():
        font_files = [(f.name, f.read_bytes()) for f in sorted(fonts.iterdir())
                      if f.is_file() and f.suffix.lower() in ('.ttf', '.otf', '.ttc') and not f.name.startswith('.')]
        if font_files:
            tree = hashlib.sha256(f'lx3-fonts:{args.chunk_bytes}:{args.part_bytes}\0'.encode())
            for relative, data in font_files:
                tree.update(relative.encode() + b'\0' + hashlib.sha256(data).digest())
            log(f'Reading fonts ({len(font_files)})')
            stored = publish_object(tree.hexdigest(), font_files, state, state_path, tool, catbox, args, '· fonts')
            support.append({'id': 'reading-fonts', 'title': 'Reading fonts', 'directory': 'Setup/Fonts',
                            'files': stored['files'], 'archive': stored['archive']})
            packaged_bytes += stored['archive']['encryptedBytes']

    catalog = {'format': 'org.libron.download.catalog', 'schemaVersion': 3, 'id': args.id, 'title': args.title,
               'createdAt': datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat(),
               'resources': entries}
    if support:
        catalog['support'] = support
    summary = {}
    for entry in entries:
        if not entry['hidden']:
            summary.setdefault(entry['language'], {}).setdefault(entry['type'], 0)
            summary[entry['language']][entry['type']] += 1
    log('Contents: ' + json.dumps(summary, ensure_ascii=False, sort_keys=True))
    log(f'Total download size: {packaged_bytes / 1_073_741_824:.2f} GiB')
    if args.dry_run:
        log('Dry run: nothing was uploaded and no code was issued.')
        return

    catalog_key = secrets.token_hex(32)
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    issued = state_dir / 'issued' / stamp
    issued.mkdir(parents=True, exist_ok=True)
    plain, sealed, check = issued / 'catalog.json', issued / 'catalog.lxc', issued / 'check.json'
    plain.write_text(json.dumps(catalog, ensure_ascii=False, sort_keys=True, separators=(',', ':')))
    run_crypto(tool, 'seal-catalog', plain, sealed, key=catalog_key)
    run_crypto(tool, 'open-catalog', sealed, check, key=catalog_key)
    if check.read_bytes() != plain.read_bytes():
        raise RuntimeError('Catalog failed its round-trip check')
    check.unlink()
    log('Uploading encrypted catalog…')
    url = catbox.upload(sealed)
    code = run_crypto(tool, 'code', url, key=catalog_key)
    record = {'title': args.title, 'created': catalog['createdAt'], 'catalogURL': url, 'code': code,
              'resources': len([e for e in entries if not e['hidden']]), 'contents': summary}
    write_json(issued / 'receipt.json', record)
    with open(state_dir / 'codes.txt', 'a') as codes:
        codes.write(f'{args.title} · {catalog["createdAt"]} · {record["resources"]} resources\n{code}\n\n')
    os.chmod(state_dir / 'codes.txt', 0o600)
    log('\nDownload code (keep it private; anyone with it can decrypt the catalog):\n')
    print(code, flush=True)


if __name__ == '__main__':
    main()
