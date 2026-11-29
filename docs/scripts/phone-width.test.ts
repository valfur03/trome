import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, it } from 'node:test';
import { fileFor, pageAddresses } from './phone-width.ts';

// The phone width check reads every page of the built site, English and French, and only them.
describe('pageAddresses', () => {
  it('lists each page of the site as the browser asks for it, and skips a redirect page', () => {
    const dist = mkdtempSync(join(tmpdir(), 'phone-width-'));
    try {
      mkdirSync(join(dist, 'fr', 'support'), { recursive: true });
      mkdirSync(join(dist, 'en'));
      writeFileSync(join(dist, 'index.html'), '<head><meta http-equiv="refresh" content="0;url=/fr/"></head>');
      writeFileSync(join(dist, '404.html'), '<html></html>');
      writeFileSync(join(dist, 'en', 'index.html'), '<html></html>');
      writeFileSync(join(dist, 'fr', 'index.html'), '<html></html>');
      writeFileSync(join(dist, 'fr', 'support', 'index.html'), '<html></html>');
      writeFileSync(join(dist, 'favicon.png'), '');
      assert.deepEqual(pageAddresses(dist), ['/404.html', '/en/', '/fr/', '/fr/support/']);
    } finally {
      rmSync(dist, { recursive: true });
    }
  });
});

// The server of the check gives the files of the built site, and nothing outside it.
describe('fileFor', () => {
  it('gives the file of a page, of an asset and of an address with a query', () => {
    assert.equal(fileFor('dist', '/fr/'), join('dist', 'fr', 'index.html'));
    assert.equal(fileFor('dist', '/404.html'), join('dist', '404.html'));
    assert.equal(fileFor('dist', '/_astro/a.css?v=1'), join('dist', '_astro', 'a.css'));
  });

  it('gives nothing for an address that leaves the folder', () => {
    assert.equal(fileFor('dist', '/../package.json'), undefined);
    assert.equal(fileFor('dist', '/%2e%2e/package.json'), undefined);
  });
});
