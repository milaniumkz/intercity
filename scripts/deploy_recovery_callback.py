#!/usr/bin/env python3
"""Add the OAuth callback to Firebase Hosting, preserving existing files/config.

Uses an existing authorized gcloud account. Saves the current release and file
manifest before creating a version; rejects a concurrent deployment. No tokens
are written to disk or stdout. The callback contains no provider credentials.
"""
import copy
import datetime
import gzip
import hashlib
import json
import os
from pathlib import Path
import ssl
import subprocess
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
SITE = 'inter-city-pkzpps'
BASE = 'https://firebasehosting.googleapis.com/v1beta1/'


def main():
    token = subprocess.check_output([
        'gcloud', 'auth', 'print-access-token',
        '--account=' + os.environ.get('GCLOUD_ACCOUNT', 'itmilanium@gmail.com')
    ], text=True, stderr=subprocess.PIPE).strip()
    context = ssl.create_default_context(cafile='/etc/ssl/cert.pem')

    def request(method, path, data=None, binary=False):
        url = path if path.startswith('https://') else BASE + path
        body = data if binary else (json.dumps(data).encode() if data is not None else None)
        req = urllib.request.Request(url, data=body, method=method, headers={
            'Authorization': 'Bearer ' + token, 'X-Goog-User-Project': SITE,
            'Content-Type': 'application/octet-stream' if binary else 'application/json'
        })
        with urllib.request.urlopen(req, context=context, timeout=60) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}

    def current():
        return request('GET', f'sites/{SITE}/releases?pageSize=1')['releases'][0]

    before = current()
    old_version = before['version']['name']
    version = request('GET', old_version)
    files = []
    page = ''
    while True:
        result = request('GET', old_version + '/files?pageSize=1000' + ('&pageToken=' + page if page else ''))
        files.extend(result.get('files', []))
        page = result.get('nextPageToken', '')
        if not page:
            break
    backup = ROOT / 'output' / 'firebase-recovery-backups' / datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S')
    backup.mkdir(parents=True, mode=0o700, exist_ok=False)
    snapshot = backup / 'before.json'
    snapshot.write_text(json.dumps({'release': before, 'version': version, 'files': files}, indent=2))
    snapshot.chmod(0o600)
    config = copy.deepcopy(version.get('config', {}))
    config.setdefault('headers', []).append({'glob': '/recovery/**', 'headers': {
        'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
        'X-Content-Type-Options': 'nosniff', 'X-Frame-Options': 'DENY'
    }})
    hashes = {item['path']: item['hash'] for item in files}
    uploads = {}
    for source, target in [('callback.html', '/recovery/callback'), ('callback.js', '/recovery/callback.js'),
                           ('index.html', '/recovery/index.html'), ('privacy.html', '/recovery/privacy.html'),
                           ('complete.html', '/recovery/complete'), ('complete.js', '/recovery/complete.js'),
                           ('apple-app-site-association', '/.well-known/apple-app-site-association'),
                           ('assetlinks.json', '/.well-known/assetlinks.json')]:
        blob = gzip.compress((ROOT / 'infra/firebase/recovery' / source).read_bytes(), mtime=0)
        digest = hashlib.sha256(blob).hexdigest()
        hashes[target] = digest
        uploads[digest] = blob
    # Exact callback has no extension, so declare its MIME type explicitly.
    config['headers'].append({'glob': '/recovery/callback', 'headers': {'Content-Type': 'text/html; charset=utf-8'}})
    config['headers'].append({'glob': '/recovery/complete', 'headers': {'Content-Type': 'text/html; charset=utf-8'}})
    config['headers'].append({'glob': '/.well-known/**', 'headers': {'Content-Type': 'application/json', 'Cache-Control': 'public, max-age=300'}})
    if current()['version']['name'] != old_version:
        raise RuntimeError('Hosting changed after backup; retry with a fresh snapshot')
    name = request('POST', f'sites/{SITE}/versions', {'config': config})['name']
    needed = request('POST', name + ':populateFiles', {'files': hashes}).get('uploadRequiredHashes', [])
    for digest in needed:
        if digest not in uploads:
            raise RuntimeError('Existing asset unavailable for reuse; existing release preserved')
        request('POST', f'https://upload-firebasehosting.googleapis.com/upload/{name}/files/{digest}', uploads[digest], binary=True)
    request('PATCH', name + '?update_mask=status', {'status': 'FINALIZED'})
    if current()['version']['name'] != old_version:
        raise RuntimeError('Concurrent Hosting release; prepared version left unpublished')
    request('POST', f'sites/{SITE}/releases?versionName={name}', {})
    if current()['version']['name'] != name:
        raise RuntimeError('Release verification failed; inspect saved backup before further changes')
    print(f'Published callback; preserved {len(files)} existing assets. Backup: {backup}')
    print(f'https://{SITE}.web.app/recovery/callback')


if __name__ == '__main__':
    main()
