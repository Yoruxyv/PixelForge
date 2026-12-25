import { chromium } from 'playwright';
import { pathToFileURL } from 'node:url';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH });
const page = await browser.newPage();
const root = resolve('evidence');
mkdirSync(root, { recursive: true });
const read = name => readFileSync(resolve(root, name), 'utf8').trim();
try {
  await page.goto(pathToFileURL(resolve('docs/uas/report.html')).href);
  if (existsSync(resolve(root, 'run.txt'))) {
    await page.locator('#run').evaluate((cell, [url, sha]) => {
      const link = document.createElement('a');
      link.href = url;
      link.textContent = 'Periksa hasil dan artefak GitHub Actions';
      cell.replaceChildren(link, ' untuk revisi ' + sha.slice(0, 12) + '. Tinjau status setiap langkah sebelum menyimpulkan hasil.');
    }, [read('run.txt'), read('revision.txt')]);
  }
  for (const [name, title] of [
    ['app-baseline.png', 'Tampilan aplikasi di klaster'],
    ['dashboard-baseline.png', 'Dasbor sebelum pembebanan'],
    ['dashboard-load.png', 'Dasbor selama pembebanan'],
    ['dashboard-recovery.png', 'Dasbor setelah pembebanan'],
  ]) {
    const path = resolve(root, name);
    if (!existsSync(path)) continue;
    await page.evaluate(async ({ url, title, name }) => {
      const section = document.createElement('section');
      const heading = document.createElement('h2');
      heading.textContent = title;
      const picture = document.createElement('img');
      picture.src = url;
      section.append(heading, picture, name);
      document.body.append(section);
      await picture.decode();
    }, { url: pathToFileURL(path).href, title, name });
  }
  await page.pdf({ path: resolve(root, 'PixelForge-UAS.pdf'), preferCSSPageSize: true, printBackground: true });
} finally {
  await browser.close();
}
