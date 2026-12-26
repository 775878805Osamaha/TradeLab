"""Offline consistency checks for the archived Phase 06 profile and host evidence."""
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def read(name):
    return json.loads((ROOT / name).read_bytes())


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def coordinates(bom):
    rows = bom['components']
    keys = {('Maven', row['group'] + ':' + row['name'], row['version']) for row in rows}
    check(len(keys) == len(rows), 'duplicate coordinate')
    return keys


def verify():
    data = read('3078181d-osv.json')
    for expected, actual in [('58a9c3dd-profile.cdx.json', '58a9c3dd-profile.cdx.json'),
                             ('profile.cdx.json', '845ad6da-profile.cdx.json')]:
        check(sha256((ROOT / actual).read_bytes()).hexdigest() == data['inputs'][expected],
              'unbound Maven inventory')
    before = coordinates(read('58a9c3dd-profile.cdx.json'))
    after = coordinates(read('845ad6da-profile.cdx.json'))
    def keys(rows):
        return Counter((r['package']['ecosystem'], r['package']['name'], r['version']) for r in rows)
    check(keys(data['previous_only']) == Counter(before - after), 'former-only inventory differs')
    current = keys(data['profile'])
    check(Counter({k:v for k,v in current.items() if k[0]=='Maven'}) == Counter(after), 'Maven mismatch')
    check(len(current) == len(data['profile']) == 119 and len(after) == 52, 'unexpected profile')
    check(sum(k[0]=='Pub' for k in current)==67, 'unexpected hosted inventory')
    check(all(r['ids']==[] for r in data['profile']), 'review current advisories')
    check(sum(len(r['ids']) for r in data['previous_only'])==4, 'review prior advisories')
    research, replay = (read('3078181d-'+part+'.json') for part in ('research','replay'))
    for item in [research, replay]:
        check(item['runtime_crc_verified'] and item['abi']=='arm64-v8a', 'runtime integrity')
        check(item['runtime_members']==item['inspected_member_count'], 'incomplete inventory')
        check(not any(item[k] for k in ('apk_built','installed','android_runtime_tested')), 'wrong scope')
        check({'orjson','vectorbt','freqtrade','nautilus_trader','ensurepip'} <= set(item['excluded_package_paths']),
              'missing exclusion')
    check(len(research['arm64_library_sha256'])==8 and len(research['extension_sha256'])==54, 'unexpected payload')
    check(research['integrated_application_id']==read('3078181d-host.json')['application_id']
          and research['integrated_broker_scope']=='accounts', 'integrated identity mismatch')
    check(research['sqlite_extension_sha256'] in research['extension_sha256'].values(), 'SQLite extension mismatch')
    check('libsqlite3_python.so' not in replay['arm64_library_sha256'], 'SQLite in replay-only host')
    print('Archived reports consistent. No live scan, APK inspection or device attestation.')


if __name__ == '__main__':
    verify()
