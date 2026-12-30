#!/usr/bin/env bash
# بينزّل خط IBM Plex Sans Arabic (ترخيص SIL OFL) من مستودع google/fonts الرسمي.
# التشغيل من مجلد flutter_app:  bash tools/fetch_fonts.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p assets/fonts
base="https://raw.githubusercontent.com/google/fonts/main/ofl/ibmplexsansarabic"
for w in Regular Medium SemiBold Bold; do
  f="assets/fonts/IBMPlexSansArabic-$w.ttf"
  if [ ! -s "$f" ]; then
    echo "downloading $f"
    curl -fsSL --retry 3 -o "$f" "$base/IBMPlexSansArabic-$w.ttf"
  fi
  # حماية من تنزيل صفحة خطأ بدل الخط (ملف الخط أكبر من 20 كيلوبايت)
  if [ "$(wc -c < "$f")" -lt 20000 ]; then echo "ملف الخط تالف: $f"; rm -f "$f"; exit 1; fi
done
echo "fonts ready"
