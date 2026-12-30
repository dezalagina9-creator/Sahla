// يولّد lib/core/localization/en_dictionary.dart من قواميس الترجمة الحالية (i18n.ts / i18n.en.ts / i18n.en2.ts).
// التشغيل من جذر المستودع:  node flutter_app/tools/gen_dictionary.mjs
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname } from 'node:path';

const root = new URL('../../', import.meta.url).pathname;
const esbuild = process.env.ESBUILD || 'esbuild';
const bundle = (f) => {
  const out = execFileSync(esbuild, [root + f, '--bundle', '--format=cjs', '--log-level=error'], { encoding: 'utf8' });
  const m = { exports: {} };
  new Function('module', 'exports', out)(m, m.exports);
  return m.exports;
};
const base = readFileSync(root + 'src/ui/i18n.ts', 'utf8');
const lit = /const EN: Record<string, string> = (\{[\s\S]*?\n\});/.exec(base);
if (!lit) throw new Error('EN literal not found in i18n.ts');
const EN = new Function('return ' + lit[1])();
const more = bundle('src/ui/i18n.en.ts').EN_MORE;
const neu = bundle('src/ui/i18n.en2.ts').EN_NEW;
for (const k of Object.keys(more)) if (!(k in EN)) EN[k] = more[k];
for (const k of Object.keys(neu)) if (!(k in EN)) EN[k] = neu[k];
const q = (s) => "'" + s.replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\$/g, '\\$').replace(/\n/g, '\\n') + "'";
const lines = Object.keys(EN).sort().map((k) => `  ${q(k)}: ${q(EN[k])},`);
const dart = `// ملف مولّد تلقائيًا من src/ui/i18n*.ts — لا تعدّله يدويًا. أعد توليده بـ: node flutter_app/tools/gen_dictionary.mjs
// المفتاح هو النص العربي والقيمة هي الإنجليزي (نفس نظام الويب بالظبط).
// ignore_for_file: prefer_single_quote_strings
const Map<String, String> kEnglishDictionary = <String, String>{
${lines.join('\n')}
};
`;
const out = root + 'flutter_app/lib/core/localization/en_dictionary.dart';
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, dart);
console.log('entries:', lines.length);
