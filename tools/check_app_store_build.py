"""Read one uploaded build's processing state using an existing App Store API key."""
import argparse
import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request


def base64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode('ascii')


def jose_signature(der):
    # OpenSSL emits ASN.1 ECDSA signatures; ES256 JWTs require fixed-width r || s.
    if len(der) < 8 or der[0] != 0x30 or der[1] != len(der) - 2:
        raise ValueError('Invalid ECDSA signature sequence')
    offset = 2
    result = b''
    for _ in range(2):
        if offset + 2 > len(der) or der[offset] != 0x02:
            raise ValueError('Invalid ECDSA signature integer')
        length = der[offset + 1]
        raw = der[offset + 2:offset + 2 + length]
        if len(raw) != length or not raw or raw[0] & 0x80:
            raise ValueError('Invalid ECDSA signature integer value')
        raw = raw.lstrip(b'\0')
        if len(raw) > 32:
            raise ValueError('Expected a P-256 signature')
        result += raw.rjust(32, b'\0')
        offset += 2 + length
    if offset != len(der):
        raise ValueError('Unexpected signature trailing bytes')
    return result


def make_token(key_path, key_id, issuer):
    now = int(time.time())
    header = {'alg': 'ES256', 'kid': key_id, 'typ': 'JWT'}
    payload = {'iss': issuer, 'iat': now - 10, 'exp': now + 1190, 'aud': 'appstoreconnect-v1'}
    message = '.'.join(base64url(json.dumps(value, separators=(',', ':')).encode())
                       for value in [header, payload])
    signature = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', str(key_path)],
                               input=message.encode(), capture_output=True, check=True).stdout
    return message + '.' + base64url(jose_signature(signature))


def get_build(token, app_id, build, marketing_version):
    query = urllib.parse.urlencode({'filter[app]': app_id, 'filter[version]': build,
                                    'include': 'preReleaseVersion,buildBetaDetail', 'limit': 25})
    request = urllib.request.Request('https://api.appstoreconnect.apple.com/v1/builds?' + query,
                                    headers={'Authorization': 'Bearer ' + token,
                                             'Accept': 'application/json'})
    try:
        with urllib.request.urlopen(request, timeout=25) as response:
            data = json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 429 or error.code >= 500:
            print(f'Apple API temporarily unavailable: HTTP {error.code}', flush=True)
            return None
        details = json.loads(error.read()).get('errors', [])
        message = '; '.join(str(item.get('detail', item.get('title', ''))) for item in details)
        raise RuntimeError(f'Apple API HTTP {error.code}: {message}') from None
    except (urllib.error.URLError, TimeoutError, OSError):
        print('Apple API network error; retrying.', flush=True)
        return None
    included = {(value['type'], value['id']): value for value in data.get('included', [])}
    for item in data.get('data', []):
        relationships = item.get('relationships', {})
        version_ref = relationships.get('preReleaseVersion', {}).get('data') or {}
        version = included.get((version_ref.get('type'), version_ref.get('id')), {})
        actual_marketing = version.get('attributes', {}).get('version')
        if actual_marketing != marketing_version:
            continue
        beta_ref = relationships.get('buildBetaDetail', {}).get('data') or {}
        beta = included.get((beta_ref.get('type'), beta_ref.get('id')), {}).get('attributes', {})
        attributes = item['attributes']
        return {'appID': app_id, 'buildID': item['id'], 'buildNumber': attributes['version'],
                'marketingVersion': actual_marketing, 'processingState': attributes.get('processingState'),
                'expired': attributes.get('expired'), 'uploadedDate': attributes.get('uploadedDate'),
                'internalBuildState': beta.get('internalBuildState'),
                'externalBuildState': beta.get('externalBuildState')}
    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--app-id', default='6817273407')
    parser.add_argument('--build', required=True)
    parser.add_argument('--marketing-version', required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    required = ['APP_STORE_CONNECT_API_KEY_ID', 'APP_STORE_CONNECT_ISSUER_ID', 'APP_STORE_CONNECT_API_KEY_P8']
    if any(not os.environ.get(name) for name in required):
        raise RuntimeError('Required App Store Connect credentials are missing')
    with tempfile.TemporaryDirectory(prefix='pageflow-build-check-') as directory:
        key_path = Path(directory) / 'api-key.p8'
        key_path.write_text(os.environ['APP_STORE_CONNECT_API_KEY_P8'], encoding='utf-8')
        key_path.chmod(0o600)
        token = make_token(key_path, os.environ[required[0]], os.environ[required[1]])
        for attempt in range(20):
            status = get_build(token, args.app_id, args.build, args.marketing_version)
            if status:
                print(json.dumps(status), flush=True)
                args.output.parent.mkdir(parents=True, exist_ok=True)
                args.output.write_text(json.dumps(status, indent=2) + '\n', encoding='utf-8')
                state = status['processingState']
                if state == 'VALID':
                    if status['expired']:
                        raise RuntimeError('The uploaded build has expired')
                    return
                if state in ['FAILED', 'INVALID']:
                    raise RuntimeError('Apple processing failed: ' + state)
            else:
                print('Waiting for the uploaded build to appear in App Store Connect.', flush=True)
            if attempt < 19:
                time.sleep(30)
    raise RuntimeError('Apple processing is not yet confirmed; see the latest status artifact')


if __name__ == '__main__':
    main()
