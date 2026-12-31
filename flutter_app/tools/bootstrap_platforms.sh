#!/usr/bin/env bash
# بيولّد مجلدات android / ios / windows (لو مش موجودة) ويطبّق إعدادات سهلة عليها:
# معرّف التطبيق com.nodeva.one (نفس التثبيتات الحالية)، الصلاحيات، رابط العودة من جوجل، minSdk 23.
# التشغيل من مجلد flutter_app:  bash tools/bootstrap_platforms.sh   (بيجهّز المنصات التلاتة دايمًا)
set -euo pipefail
cd "$(dirname "$0")/.."
PLATFORMS="android ios windows"
CSV=$(echo "$PLATFORMS" | tr ' ' ',')

flutter create --project-name sahla --org com.nodeva --platforms "$CSV" --no-overwrite . >/dev/null
bash tools/fetch_fonts.sh

if echo "$PLATFORMS" | grep -qw android; then
  GR=$(ls android/app/build.gradle.kts android/app/build.gradle 2>/dev/null | head -1)
  sed -i -E 's/applicationId = "[^"]+"/applicationId = "com.nodeva.one"/; s/applicationId "[^"]+"/applicationId "com.nodeva.one"/' "$GR"
  sed -i -E 's/minSdk = flutter\.minSdkVersion/minSdk = 23/; s/minSdkVersion flutter\.minSdkVersion/minSdkVersion 23/' "$GR"
  M=android/app/src/main/AndroidManifest.xml
  if ! grep -q 'android.permission.CAMERA' "$M"; then
    python3 - "$M" <<'PY'
import sys, re
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
perms = '''    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.CAMERA" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" />
    <uses-feature android:name="android.hardware.camera" android:required="false" />
'''
s = s.replace('<application', perms + '    <application', 1)
link = '''            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="com.nodeva.one" android:host="login-callback" />
            </intent-filter>
'''
s = s.replace('</activity>', link + '        </activity>', 1)
s = s.replace('android:label="sahla"', 'android:label="Sahla"')
open(p, 'w', encoding='utf-8').write(s)
PY
  fi
fi

if echo "$PLATFORMS" | grep -qw ios; then
  sed -i.bak 's/com\.nodeva\.sahla/com.nodeva.one/g' ios/Runner.xcodeproj/project.pbxproj && rm -f ios/Runner.xcodeproj/project.pbxproj.bak
  python3 - <<'PY'
import plistlib
p = 'ios/Runner/Info.plist'
d = plistlib.load(open(p, 'rb'))
d['CFBundleDisplayName'] = 'Sahla'
d['NSCameraUsageDescription'] = 'الكاميرا لقراءة الباركود و QR'
d['NSLocationWhenInUseUsageDescription'] = 'الموقع للتوصيل وتتبع الطلبات'
d['NSBluetoothAlwaysUsageDescription'] = 'البلوتوث للاتصال بالطابعة الحرارية'
d['ITSAppUsesNonExemptEncryption'] = False
d['CFBundleURLTypes'] = [{'CFBundleURLName': 'com.nodeva.one', 'CFBundleURLSchemes': ['com.nodeva.one']}]
plistlib.dump(d, open(p, 'wb'))
PY
fi

# كود Drift المولّد (app_database.g.dart)
dart run build_runner build --delete-conflicting-outputs >/dev/null

# أيقونات التطبيق وشاشة الإقلاع الأصلية (ألوان مطابقة لأول إطار في التطبيق)
dart run flutter_launcher_icons >/dev/null
dart run flutter_native_splash:create >/dev/null
echo "platforms ready: $PLATFORMS"
