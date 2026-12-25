import { chromium } from 'playwright';
import { pathToFileURL } from 'node:url';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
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
  if (existsSync(resolve(root, 'availability.json'))) {
    const json = name => JSON.parse(read(name + '.json'));
    const availability = json('availability');
    const traffic = json('traffic');
    const load = json('api-load');
    const activity = read('hpa.log').split('\n').map(line => {
      const [, cpu, ready] = line.match(/cpu=(-?\d+) desired=-?\d+ ready=(\d+)/);
      return { cpu: Number(cpu), ready: Number(ready) };
    });
    const changes = activity.map(r => r.ready).filter((n,i,a) => !i || n !== a[i-1]);
    const transitions = ['forward','undo','restore'].map(key => json(key));
    const rows = Object.entries({
      home: 'Halaman utama', api: 'API via Nginx', usage: 'Kuota via Nginx',
      live: 'Proses API', ready: 'Kesiapan', quota: 'Kuota uji',
    }).map(([key, label]) => {
      const row = availability[key];
      const codes = Object.entries(row.statuses).map(([code,n]) => code + ' × ' + n).join(', ');
      return [label, codes, row.errors, row.firstFailureToSuccessMs ?? 'n/a'];
    });
    const stats = Object.entries({
      ...traffic.stats, 'api': load.api, 'usage': load.usage,
    }).map(([kind, r]) => [kind, r.count, r.perSecond.toFixed(2), r.p50.toFixed(1), r.p95.toFixed(1)]);
    await page.evaluate(({ rows, stats, peak, steps, client, exports, errors }) => {
      const section = document.createElement('section');
      const add = (tag, text) => {
        const el = document.createElement(tag);
        el.textContent = text;
        section.append(el);
        return el;
      };
      const table = (labels, values) => {
        const el = add('table', '');
        for (const [index, row] of [labels, ...values].entries()) {
          const tr = el.insertRow();
          for (const value of row) {
            const cell = document.createElement(index ? 'td' : 'th');
            cell.textContent = value;
            tr.append(cell);
          }
        }
      };
      add('header', 'PIXELFORGE   /   HASIL EKSEKUSI');
      add('h2', 'Ketersediaan selama pengujian');
      table(['Jalur', 'HTTP × jumlah', 'Gagal', 'Pulih (ms)'], rows);
      add('p', 'Durasi dihitung dari awal sampel gagal pertama sampai respons sukses setelah kegagalan terakhir. Tanda kosong berarti tidak ada durasi terukur. Interval tiap jalur berbeda. Status 502 berasal dari proksi, sedangkan 503 menunjukkan ketidaksiapan layanan.');
      add('h3', 'Pembaruan dan penskalaan otomatis');
      add('p', 'Tiga transisi menghasilkan ' + exports + ' ekspor JPEG. Jumlah kesalahan peramban tercatat ' + errors + '. Puncak CPU Nginx mencapai ' + peak + '% dari permintaan. Jumlah Pod siap berubah mengikuti urutan ' + steps + '.');
      add('p', 'Beban manifes statis selama tiga menit').className = 'note';
      add('code', client);
      add('h3', 'Lalu lintas aplikasi saat pembebanan');
      table(['Jenis', 'Jumlah', 'Per detik', 'p50 (ms)', 'p95 (ms)'], stats);
      add('p', 'Baris edit-export mengukur alur interaksi sampai berkas selesai diunduh. Baris lainnya mengukur permintaan. Laju mencakup jeda pengujian. Pengujian ini tidak mengukur inferensi AI atau kapasitas produksi.');
      document.body.append(section);
    }, {
      rows, stats, peak: Math.max(...activity.map(r => r.cpu)), steps: changes.join(' → '),
      client: read('load.log'), exports: transitions.flatMap(t => t.sessions).filter(s => s.exported).length,
      errors: transitions.flatMap(t => t.errors).length + traffic.errors.length,
    });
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
    }, { url: 'data:image/png;base64,' + readFileSync(path).toString('base64'), title, name });
  }
  writeFileSync(resolve(root, 'PixelForge-UAS.html'), await page.content());
  await page.pdf({ path: resolve(root, 'PixelForge-UAS.pdf'), preferCSSPageSize: true, printBackground: true });
} finally {
  await browser.close();
}
