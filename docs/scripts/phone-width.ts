import { readdirSync, readFileSync } from 'node:fs';
import { join, normalize, sep } from 'node:path';
import { isRedirectPage } from './site-icon.ts';

// The widths of the readers' screens: the phones that riders hold, an iPhone SE or mini (375 px) and a recent iPhone (390 px),
// and the laptop of a maintainer (1280 px), where the sidebars take room from the page.
export const screenWidths = [375, 390, 1280];
// The width where the French marks are read: the one where the defects were seen, and where the review looks.
export const frenchMarksWidth = 390;

// The address of each page of the built site, as the browser asks for it ('/fr/support/', '/404.html').
// A redirect page is skipped: the browser leaves it at once, for a page that is in the list.
export function pageAddresses(distFolder: string): string[] {
  const files = readdirSync(distFolder, { recursive: true, encoding: 'utf8' }).filter((path) => path.endsWith('.html'));
  return files
    .filter((file) => !isRedirectPage(readFileSync(join(distFolder, file), 'utf8')))
    .map((file) => '/' + file.split(sep).join('/').replace(/(^|\/)index\.html$/, '$1'))
    .sort();
}

// The file of the built site that an address names, or undefined when the address leaves the folder.
export function fileFor(distFolder: string, address: string): string | undefined {
  const path = decodeURIComponent(address.split(/[?#]/)[0]);
  const file = normalize(join(distFolder, path.endsWith('/') ? path + 'index.html' : path));
  return file.startsWith(normalize(distFolder) + sep) ? file : undefined;
}

// Runs in the page, after its load event: what a reader of this width sees wrong, one line each.
// - The page is wider than the screen, so it scrolls sideways (docs/README.md, "Review a page", point 14).
// - With frenchMarks, on a French page, a line starts with », :, ;, ? or !, or ends with a lone « ("Keep a line from breaking at the wrong place").
// It holds its helpers inside, since the browser gets only the text of this function.
export function readLayout(frenchMarks: boolean): string[] {
  const found: string[] = [];
  const root = document.documentElement;
  const width = root.clientWidth;
  if (root.scrollWidth > width) {
    // The deepest elements that pass the right edge of the screen are the cause.
    const past = [...document.body.querySelectorAll('*')].filter((element) => element.getBoundingClientRect().right > width + 0.5);
    const causes = past.filter((element) => !past.some((other) => other !== element && element.contains(other)));
    const names = causes.slice(0, 3).map((element) => `<${element.tagName.toLowerCase()}> "${(element.textContent ?? '').trim().slice(0, 40)}"`);
    found.push(`wider than the screen: ${root.scrollWidth} px, pushed by ${names.join(', ')}`);
  }
  if (!frenchMarks || !root.lang.startsWith('fr')) {
    return found;
  }

  const rectOf = (node: Text, index: number) => {
    const range = document.createRange();
    range.setStart(node, index);
    range.setEnd(node, index + 1);
    return range.getClientRects()[0];
  };
  const onOneLine = (a: DOMRect, b: DOMRect) => a.bottom > b.top + 2 && a.top < b.bottom - 2;
  const blockOf = (node: Text) => {
    let element = node.parentElement;
    while (element && getComputedStyle(element).display.startsWith('inline')) {
      element = element.parentElement;
    }
    return element;
  };
  // The words around the break, so that the reader finds the line: the end of the line before it and the start of the next.
  const say = (what: string, before: Text, beforeIndex: number, after: Text, afterIndex: number) => {
    const words = `${before.data.slice(Math.max(0, beforeIndex - 30), beforeIndex + 1)} ⏎ ${after.data.slice(afterIndex, afterIndex + 30)}`;
    found.push(`${what}: "${words.replace(/\s+/g, ' ').trim()}"`);
  };

  // The last letter or mark of the block, and a « that waits for the next one.
  let last: { node: Text; index: number; block: Element | null } | undefined;
  let opening: { node: Text; index: number; block: Element | null } | undefined;
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
    acceptNode: (node) =>
      node.parentElement?.closest('pre, script, style, noscript, template, [hidden], .sr-only') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
  });
  for (let node = walker.nextNode() as Text | null; node; node = walker.nextNode() as Text | null) {
    // A text that the screen does not show (a closed menu) has no box.
    const whole = document.createRange();
    whole.selectNodeContents(node);
    if (whole.getClientRects().length === 0) {
      continue;
    }
    const block = blockOf(node);
    for (let index = 0; index < node.data.length; index += 1) {
      const mark = node.data[index];
      if (/\s/.test(mark)) {
        continue;
      }
      if (opening && opening.block === block) {
        const before = rectOf(opening.node, opening.index);
        const here = rectOf(node, index);
        if (before && here && !onOneLine(before, here)) {
          say('a line ends with «', opening.node, opening.index, node, index);
        }
      }
      opening = undefined;
      // A line can break only at a space, or where an element such as an inline code ends.
      const afterBreak = index === 0 || /\s/.test(node.data[index - 1]);
      if ('»:;?!'.includes(mark) && afterBreak && last && last.block === block) {
        const before = rectOf(last.node, last.index);
        const here = rectOf(node, index);
        if (before && here && !onOneLine(before, here)) {
          say(`a line starts with ${mark}`, last.node, last.index, node, index);
        }
      }
      if (mark === '«' && (index === node.data.length - 1 || /\s/.test(node.data[index + 1]))) {
        opening = { node, index, block };
      }
      last = { node, index, block };
    }
  }
  return found;
}
