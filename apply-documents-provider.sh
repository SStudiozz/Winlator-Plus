#!/usr/bin/env bash
set -euo pipefail

src_root="${1:?extracted source root required}"
repo_root="$(cd "$(dirname "$0")" && pwd)"
target_dir="$src_root/app/app/src/main/java/com/winlator/storage"
manifest="$src_root/app/app/src/main/AndroidManifest.xml"
mkdir -p "$target_dir"
cp "$repo_root/android-src/com/winlator/storage/WinlatorDocumentsProvider.java" "$target_dir/WinlatorDocumentsProvider.java"

python3 - "$manifest" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
provider = '''
        <provider
            android:name="com.winlator.storage.WinlatorDocumentsProvider"
            android:authorities="com.winlator.documents"
            android:exported="true"
            android:grantUriPermissions="true"
            android:permission="android.permission.MANAGE_DOCUMENTS">
            <intent-filter>
                <action android:name="android.content.action.DOCUMENTS_PROVIDER" />
            </intent-filter>
        </provider>
'''
if 'com.winlator.storage.WinlatorDocumentsProvider' not in s:
    marker = '    </application>'
    if marker not in s:
        raise SystemExit('application closing tag not found')
    s = s.replace(marker, provider + marker, 1)
p.write_text(s)
PY

grep -q 'com.winlator.storage.WinlatorDocumentsProvider' "$manifest"
test -s "$target_dir/WinlatorDocumentsProvider.java"
