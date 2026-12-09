import { createOctaneCompiler } from 'octane/compiler/bundler';
import { resolve, dirname } from 'node:path';
import { readFileSync, existsSync } from 'node:fs';

const projectRoot = process.cwd();
const octaneRoot = resolve(projectRoot, 'node_modules/octane/dist');
const shadcnRoot = resolve(projectRoot, 'node_modules/@octanejs/shadcn/src/bases/base-ui');
const compiler = createOctaneCompiler({ root: projectRoot, environment: 'client', hmr: false, dev: false });

function declaresOctane(file: string): boolean {
  let current = dirname(file);
  while (current.startsWith(projectRoot)) {
    const manifest = resolve(current, 'package.json');
    if (existsSync(manifest)) {
      try {
        if (JSON.parse(readFileSync(manifest, 'utf8')).octane) return true;
      } catch { return false; }
    }
    if (current === projectRoot) break;
    current = dirname(current);
  }
  return false;
}

declare module 'bun' {
  interface BunPluginBuilder {
    onResolve(options: { filter: RegExp }, callback: (args: { path: string; importer: string }) => { path: string } | null): void;
    onLoad(options: { filter: RegExp; namespace?: string }, callback: (args: { path: string }) => { contents: string; loader: string } | null): void;
  }
}

Bun.plugin({
  name: 'octane-client-runtime-tests',
  setup(build) {
    build.onResolve({ filter: /^octane$/ }, () => ({ path: resolve(octaneRoot, 'index.js') }));
    build.onResolve({ filter: /^octane\/internal\/client$/ }, () => ({ path: resolve(octaneRoot, 'internal/client.js') }));
    build.onResolve({ filter: /^@octanejs\/shadcn\/base-ui\/(.+)$/ }, ({ path }) => {
      const name = path.slice('@octanejs/shadcn/base-ui/'.length);
      return { path: resolve(shadcnRoot, 'ui', `${name}.tsrx`) };
    });
    build.onLoad({ filter: /\.(?:tsrx|ts)$/i, namespace: 'file' }, ({ path }) => {
      const source = readFileSync(path, 'utf8');
      if (!path.endsWith('.tsrx') && !declaresOctane(path)) return { contents: source, loader: 'ts' };
      const transformed = compiler.transform(source, path, { environment: 'client', hmr: false, dev: false });
      return transformed?.kind === 'compile' ? { contents: transformed.code, loader: 'js' } : { contents: source, loader: 'ts' };
    });
  },
});
