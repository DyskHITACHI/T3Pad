import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const repoRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..');
const harnessPath = path.join(repoRoot, 'T3Pad', 'Resources', 'preview-harness.html');
const html = fs.readFileSync(harnessPath, 'utf8');

// 1. Validate CSP directives required by WebKit for esbuild-wasm
assert.match(html, /'wasm-unsafe-eval'/, 'CSP must include wasm-unsafe-eval');
assert.match(html, /worker-src\s+'self'\s+blob:/, 'CSP must allow blob: workers for esbuild-wasm');
assert.match(html, /https:\/\/esm\.sh/, 'CSP must allow esm.sh for external React/npm imports');
assert.match(html, /https:\/\/cdn\.tailwindcss\.com/, 'CSP must allow Tailwind CDN');

// 2. Load esbuild-wasm from ESBUILD_WASM_PATH, local node_modules, or global install
const esbuildCandidates = [
  process.env.ESBUILD_WASM_PATH,
  path.join(repoRoot, 'Tests', 'node_modules', 'esbuild-wasm'),
  'esbuild-wasm',
].filter(Boolean);
let esbuild;
for (const candidate of esbuildCandidates) {
  try {
    esbuild = require(candidate);
    break;
  } catch {
    // try next candidate
  }
}
assert.ok(
  esbuild,
  'Could not resolve esbuild-wasm. Install it (`npm --prefix Tests install --no-save esbuild-wasm`) or set ESBUILD_WASM_PATH.'
);

// 3. Extract the exact VFS plugin builder from preview-harness.html and run it against real esbuild-wasm!
const fnStart = html.indexOf('function normalizePath(');
const fnEnd = html.indexOf('async function compileWorkspaceFromManifest(');
assert.ok(fnStart !== -1 && fnEnd !== -1 && fnEnd > fnStart, 'Could not locate VFS plugin functions in preview-harness.html');
const extractedCode = html.slice(fnStart, fnEnd);

const factory = new Function(`${extractedCode}; return { createVfsPlugin };`);
const { createVfsPlugin } = factory();

const sampleFiles = {
  '/src/index.tsx': `
    import React from 'react';
    import { createRoot } from 'react-dom/client';
    import App from './App';
    import './styles.css';
    createRoot(document.getElementById('root')!).render(<App />);
  `,
  '/src/App.tsx': `
    import React, { useState } from 'react';
    export default function App() {
      const [count, setCount] = useState<number>(1);
      return (
        <div className="p-6 bg-slate-900 text-white rounded-2xl">
          <h1>T3Pad TSX Test</h1>
          <button onClick={() => setCount(count + 1)}>{count}</button>
        </div>
      );
    }
  `,
  '/src/styles.css': `
    body { background-color: #020617; color: #f8fafc; }
  `
};

const result = await esbuild.build({
  entryPoints: ['/src/index.tsx'],
  bundle: true,
  format: 'esm',
  target: ['es2022', 'safari17'],
  jsx: 'automatic',
  jsxImportSource: 'react',
  plugins: [createVfsPlugin(sampleFiles)],
  write: false,
});

assert.equal(result.errors.length, 0, 'Expected zero esbuild errors');
const bundleText = result.outputFiles[0].text;
assert.match(bundleText, /https:\/\/esm\.sh\/react(?:\/jsx-runtime)?\?dev/, 'Expected React ESM import rewritten to esm.sh');
assert.match(bundleText, /https:\/\/esm\.sh\/react-dom\/client\?dev/, 'Expected react-dom/client ESM import rewritten to esm.sh');
assert.match(bundleText, /T3Pad TSX Test/, 'Expected compiled App.tsx content in output bundle');
assert.match(bundleText, /#020617/, 'Expected CSS style injection compiled into output bundle');

console.log('esbuild-wasm VFS preview test PASSED! Output bytes:', bundleText.length);
await esbuild.stop();
