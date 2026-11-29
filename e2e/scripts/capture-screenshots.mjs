#!/usr/bin/env node
/**
 * Capture full-page desktop and mobile screenshots for Light Score routes.
 *
 * Usage:
 *   SERVICE_URL=http://127.0.0.1:5000 node e2e/scripts/capture-screenshots.mjs --out /tmp/shots / /no-scores
 */
import fsSync from 'node:fs';
import fs from 'node:fs/promises';
import path from 'node:path';
import { chromium } from '@playwright/test';

function parseArgs(argv) {
  let outDir = '/tmp/light-score-screenshots';
  const routes = [];

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--out' || arg === '-o') {
      if (i + 1 >= argv.length) {
        throw new Error('Missing directory argument after --out');
      }
      outDir = argv[i + 1];
      i += 1;
    } else if (arg.startsWith('--out=')) {
      outDir = arg.slice('--out='.length);
    } else {
      routes.push(arg);
    }
  }

  return {
    outDir,
    routes:
      routes.length > 0 ? routes : ['/', '/no-scores', '/?seasonType=3&week=1'],
  };
}

function slugifyRoute(route) {
  if (route === '/' || route === '') {
    return 'home';
  }
  return (
    route
      .replace(/^\/+/, '')
      .replace(/[^a-zA-Z0-9]+/g, '-')
      .replace(/^-+|-+$/g, '')
      .toLowerCase() || 'home'
  );
}

async function main() {
  const { outDir, routes } = parseArgs(process.argv.slice(2));
  const baseUrl = (process.env.SERVICE_URL || 'http://localhost:5000')
    .trim()
    .replace(/\/$/, '');

  await fs.mkdir(outDir, { recursive: true });

  const viewports = [
    { label: 'desktop', width: 1280, height: 800, isMobile: false },
    { label: 'mobile', width: 390, height: 844, isMobile: true },
  ];

  const useBundledChromium = fsSync.existsSync(chromium.executablePath());
  const browser = await chromium.launch(
    useBundledChromium
      ? { headless: true }
      : { headless: true, channel: 'chrome' },
  );
  try {
    for (const vp of viewports) {
      const context = await browser.newContext({
        viewport: { width: vp.width, height: vp.height },
        isMobile: vp.isMobile,
      });
      const page = await context.newPage();

      for (const route of routes) {
        const normalizedRoute = route.startsWith('/') ? route : `/${route}`;
        const targetUrl = `${baseUrl}${normalizedRoute}`;
        const fileName = `${slugifyRoute(normalizedRoute)}-${vp.label}.png`;
        const filePath = path.resolve(outDir, fileName);

        await page.goto(targetUrl, { waitUntil: 'networkidle' });
        await page.screenshot({ path: filePath, fullPage: true });
        console.log(`📸 Saved ${vp.label} screenshot (${normalizedRoute}): ${filePath}`);
      }

      await context.close();
    }
  } finally {
    await browser.close();
  }
}

main().catch((err) => {
  console.error('[screenshots] Failed to capture screenshots:', err);
  process.exit(1);
});
