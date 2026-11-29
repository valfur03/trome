// The phone width check of the built site: each page at the width of a phone, and of a laptop, in a headless Google Chrome.
// It fails, and names the page, when a page is wider than the screen, or a French line starts or ends with a lone mark (scripts/phone-width.ts).
// It needs Google Chrome, and no download: playwright-core drives the Chrome of the Mac or of the GitHub runner.
// Each page is read after its load event and its fonts, with no wait for a time, so a slow machine only makes it slower.
import { createReadStream, existsSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import { extname } from 'node:path';
import { chromium, type Browser, type Page } from 'playwright-core';
import { fileFor, frenchMarksWidth, pageAddresses, screenWidths, readLayout } from './phone-width.ts';

const dist = 'dist';
const types: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css',
  '.js': 'text/javascript',
  '.json': 'application/json',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.avif': 'image/avif',
  '.jpg': 'image/jpeg',
  '.woff2': 'font/woff2',
};

// Two pages made wrong on purpose: the check must see each fault, or it reads nothing and fails.
const selfTests = [
  {
    name: 'a page wider than the screen',
    html: '<html lang="en"><body style="margin:0"><div style="width:600px">wide</div></body></html>',
    expected: /^wider than the screen/,
  },
  {
    name: 'a French line that starts with :',
    html: '<html lang="fr"><body style="margin:0"><p style="width:8ch;font:16px monospace">abcdefg :</p></body></html>',
    expected: /^a line starts with :/,
  },
  {
    name: 'a French line that ends with «',
    html: '<html lang="fr"><body style="margin:0"><p style="width:8ch;font:16px monospace">abcde « xyzwvut</p></body></html>',
    expected: /^a line ends with «/,
  },
];

const server = createServer((request, response) => {
  const file = fileFor(dist, request.url ?? '/');
  if (!file || !existsSync(file) || !statSync(file).isFile()) {
    response.writeHead(404).end();
    return;
  }
  response.writeHead(200, { 'content-type': types[extname(file)] ?? 'application/octet-stream' });
  createReadStream(file).pipe(response);
});

async function readPage(page: Page, width: number): Promise<string[]> {
  await page.evaluate(() => document.fonts.ready);
  const screen = await page.evaluate(() => document.documentElement.clientWidth);
  if (screen !== width) {
    return [`the screen is ${screen} px wide, not ${width} px: a scroll bar takes room that a phone does not have`];
  }
  return page.evaluate(readLayout, width === frenchMarksWidth);
}

// The pages made wrong on purpose, at the width where every fault shows.
async function selfTest(browser: Browser): Promise<string[]> {
  const failures: string[] = [];
  const context = await browser.newContext({ viewport: { width: frenchMarksWidth, height: 844 } });
  const page = await context.newPage();
  for (const test of selfTests) {
    await page.setContent(test.html, { waitUntil: 'load' });
    const found = await readPage(page, frenchMarksWidth);
    if (!found.some((line) => test.expected.test(line))) {
      failures.push(`The check does not see ${test.name}, so it cannot be trusted: fix scripts/phone-width.ts (it found: ${found.join('; ') || 'nothing'})`);
    }
  }
  await context.close();
  return failures;
}

async function run(browser: Browser, origin: string): Promise<string[]> {
  const failures = await selfTest(browser);
  for (const width of screenWidths) {
    const context = await browser.newContext({ viewport: { width, height: 844 } });
    const page = await context.newPage();
    for (const address of pageAddresses(dist)) {
      await page.goto(origin + address, { waitUntil: 'load' });
      for (const line of await readPage(page, width)) {
        failures.push(`${address} at ${width} px: ${line}`);
      }
    }
    await context.close();
  }
  return failures;
}

await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
const origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
let browser: Browser | undefined;
let failures: string[] = [];
try {
  browser = await chromium.launch({ channel: 'chrome', headless: true });
  failures = await run(browser, origin);
} catch (error) {
  const message = error instanceof Error ? error.message : String(error);
  failures = [/not found|executable doesn't exist/i.test(message) ? `The phone width check needs Google Chrome, and found none: install it from https://www.google.com/chrome/ (${message.split('\n')[0]})` : message];
} finally {
  await browser?.close();
  server.close();
}

const count = pageAddresses(dist).length;
if (failures.length > 0) {
  console.error(`${failures.length} fault(s) on the screen of a reader. Fix each page so that it fits, as docs/README.md says ("Review a page", point 14, and "Keep a line from breaking at the wrong place"):`);
  failures.forEach((line) => console.error(`  ${line}`));
  process.exit(1);
}
console.log(`Phone width: ${count} pages fit at ${screenWidths.join(', ')} px, and no French line starts or ends with a lone mark at ${frenchMarksWidth} px.`);
