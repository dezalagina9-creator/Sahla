import sharp from 'sharp';
import { mkdir, readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const mark = await readFile(new URL('../public/sahla-mark.svg', import.meta.url));
const logo = await readFile(new URL('../public/sahla-logo.svg', import.meta.url));
const bg = { r: 244, g: 248, b: 252, alpha: 1 };

async function tile(size, scale = 0.76, circle = false) {
  const shape = circle
    ? Buffer.from(`<svg width="${size}" height="${size}" xmlns="http://www.w3.org/2000/svg"><circle cx="${size/2}" cy="${size/2}" r="${size/2}" fill="#f4f8fc"/></svg>`)
    : { create: { width: size, height: size, channels: 4, background: bg } };
  const art = await sharp(mark).resize(Math.round(size * scale), Math.round(size * scale), { fit: 'contain' }).png().toBuffer();
  return sharp(shape).composite([{ input: art, gravity: 'centre' }]).png().toBuffer();
}
async function foreground(size) {
  const art = await sharp(mark).resize(Math.round(size * 0.68), Math.round(size * 0.68), { fit: 'contain' }).png().toBuffer();
  return sharp({ create: { width: size, height: size, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
    .composite([{ input: art, gravity: 'centre' }]).png().toBuffer();
}
for (const [density, size] of Object.entries({ mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192 })) {
  const dir = new URL(`../resources/android/mipmap-${density}/`, import.meta.url);
  await mkdir(dir, { recursive: true });
  await Promise.all([
    sharp(await tile(size)).toFile(fileURLToPath(new URL('ic_launcher.png', dir))),
    sharp(await foreground(size)).toFile(fileURLToPath(new URL('ic_launcher_foreground.png', dir))),
    sharp(await tile(size, 0.76, true)).toFile(fileURLToPath(new URL('ic_launcher_round.png', dir)))
  ]);
}
await mkdir(new URL('../resources/ios/', import.meta.url), { recursive: true });
await sharp(await tile(1024, 0.78)).toFile(fileURLToPath(new URL('../resources/ios/AppIcon-512@2x.png', import.meta.url)));
await mkdir(new URL('../build/', import.meta.url), { recursive: true });
await sharp(await tile(512, 0.78)).toFile(fileURLToPath(new URL('../build/icon.png', import.meta.url)));
await sharp(await tile(192, 0.78)).toFile(fileURLToPath(new URL('../public/sahla-pwa-192.png', import.meta.url)));
await sharp(await tile(512, 0.78)).toFile(fileURLToPath(new URL('../public/sahla-pwa-512.png', import.meta.url)));
console.log('Sahla native, desktop and PWA icons generated from the brand mark.');
