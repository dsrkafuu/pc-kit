#!/usr/bin/env bun

import {
  closeSync,
  lstatSync,
  mkdirSync,
  openSync,
  readFileSync,
  readdirSync,
  realpathSync,
  rmdirSync,
  unlinkSync,
  writeSync,
  type Stats,
} from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, isAbsolute, join, resolve } from 'node:path';
import { createInterface } from 'node:readline/promises';
import { parseArgs } from 'node:util';

const apps = ['ChatGPT', 'Codex', 'VSCode', 'Antigravity', 'OpenCode'] as const;
type App = (typeof apps)[number];
type Target = { app: App; path: string; kind: 'directory' | 'file'; stale?: boolean };
type Entry = { path: string; info: Stats };
type Warn = (message: string) => void;

const appNames = new Map<string, App>([
  ...apps.map((app) => [app.toLowerCase(), app] as const),
  ['agy', 'Antigravity'],
  ['copilot', 'VSCode'],
  ['vscodecopilot', 'VSCode'],
]);

const browserCaches = [
  'Cache',
  'Code Cache',
  'GPUCache',
  'DawnGraphiteCache',
  'DawnWebGPUCache',
  'GraphiteDawnCache',
  'GrShaderCache',
  'ShaderCache',
  'GPUPersistentCache',
];
const sevenDays = 7 * 24 * 60 * 60 * 1000;
const uid = process.getuid?.();

const help = `用法：bun cleanup-ai-app-cache.ts [选项]

默认扫描 ChatGPT、Codex、VS Code（含 Copilot）、Google Antigravity 和 OpenCode。
默认列出缓存和诊断日志，应用退出后输入 y 确认清理。

  --app <应用>                ChatGPT、Codex、VSCode（copilot）、Antigravity（agy）、OpenCode
                              可重复或用逗号分隔
  --what-if, --dry-run         只预览
  --yes                       跳过交互确认，仍须退出选中的应用
  --include-plugin-caches     包含满 7 天未修改的 Codex 远程插件安装暂存
  --include-runtime-caches    包含满 7 天未修改的 Codex 运行时安装暂存
  --help                      显示用法

清理日志写入 ~/Library/Logs/ai-app-cache-cleanup/。`;

function readOptions() {
  const { values } = parseArgs({
    options: {
      app: { type: 'string', multiple: true },
      'what-if': { type: 'boolean' },
      'dry-run': { type: 'boolean' },
      yes: { type: 'boolean' },
      'include-plugin-caches': { type: 'boolean' },
      'include-runtime-caches': { type: 'boolean' },
      help: { type: 'boolean', short: 'h' },
    },
  });
  const selected = new Set<App>();
  for (const name of (values.app ?? apps).flatMap((value) => value.split(','))) {
    const app = appNames.get(name.trim().toLowerCase());
    if (!app)
      throw new Error(`未知应用 ${JSON.stringify(name)}，可选 ${[...appNames.keys()].join('、')}`);
    selected.add(app);
  }
  return { values, selected, preview: values['what-if'] || values['dry-run'] };
}

function absolutePath(value: string, userHome: string, name: string) {
  const expanded = value.startsWith('~/') ? join(userHome, value.slice(2)) : value;
  if (!isAbsolute(expanded) || resolve(expanded) === '/') {
    throw new Error(`${name} 必须是非根目录的绝对路径`);
  }
  return resolve(expanded);
}

function pathKey(path: string) {
  return path.normalize('NFC').toLowerCase();
}

function pathInside(path: string, root: string) {
  return pathKey(path).startsWith(`${pathKey(root)}/`);
}

function statIfPresent(path: string) {
  try {
    return lstatSync(path);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return undefined;
    throw error;
  }
}

function physicalPath(path: string, info: Stats) {
  if (info.isSymbolicLink() || realpathSync(path) !== path) {
    throw new Error(`路径包含符号链接或别名：${path}`);
  }
  if (info.uid !== uid) throw new Error(`路径不属于当前用户：${path}`);
}

function directoryChildren(path: string) {
  const info = statIfPresent(path);
  if (!info) return [];
  physicalPath(path, info);
  if (!info.isDirectory()) throw new Error(`路径不是目录：${path}`);
  return readdirSync(path, { withFileTypes: true });
}

function sqliteHomes(codexHome: string, userHome: string) {
  const homes: string[] = [];
  function add(value: unknown, source: string) {
    if (typeof value !== 'string') throw new Error(`${source} 的 sqlite_home 必须为字符串`);
    const path = absolutePath(value, userHome, source);
    homes.push(path);
    if (statIfPresent(path)) homes.push(realpathSync(path));
  }
  function readTables(table: unknown, source: string) {
    if (!table || typeof table !== 'object') return;
    for (const [key, value] of Object.entries(table)) {
      if (key === 'sqlite_home') add(value, source);
      else readTables(value, source);
    }
  }

  if (process.env.CODEX_SQLITE_HOME) add(process.env.CODEX_SQLITE_HOME, 'CODEX_SQLITE_HOME');
  for (const entry of directoryChildren(codexHome)) {
    if (!/^(?:.*\.)?config\.toml$/i.test(entry.name)) continue;
    const path = join(codexHome, entry.name);
    const info = lstatSync(path);
    physicalPath(path, info);
    if (!info.isFile()) throw new Error(`Codex 配置应为普通文件：${path}`);
    try {
      readTables(Bun.TOML.parse(readFileSync(path, 'utf8')), path);
    } catch {
      throw new Error(`无法确认 Codex 的 SQLite 位置，请检查 ${path}`);
    }
  }
  return homes;
}

function discover(userHome: string, options: ReturnType<typeof readOptions>, warn: Warn) {
  const { selected, values } = options;
  const library = join(userHome, 'Library');
  const support = join(library, 'Application Support');
  const caches = join(library, 'Caches');
  const logs = join(library, 'Logs');
  const defaultCodexHome = join(userHome, '.codex');
  const defaultCopilotHome = join(userHome, '.copilot');
  const codexHome = selected.has('Codex')
    ? absolutePath(process.env.CODEX_HOME || defaultCodexHome, userHome, 'CODEX_HOME')
    : defaultCodexHome;
  const copilotHome = selected.has('VSCode')
    ? absolutePath(process.env.COPILOT_HOME || defaultCopilotHome, userHome, 'COPILOT_HOME')
    : defaultCopilotHome;
  const codexRuntimes = join(userHome, '.cache/codex-runtimes');
  const agyHome = join(userHome, '.gemini/antigravity');
  const agyCliHome = join(userHome, '.gemini/antigravity-cli');
  const targets: Target[] = [];
  const protectedRoots = [
    join(codexRuntimes, 'codex-primary-runtime'),
    ...['artifact-sessions', 'executor-plugins', 'storage-cache'].map((name) =>
      join(support, 'Codex', name),
    ),
    ...[defaultCodexHome, codexHome].flatMap((root) =>
      [
        'auth.json',
        'sessions',
        'archived_sessions',
        'worktrees',
        'attachments',
        'visualizations',
        'browser',
        'computer-use',
        'memories',
        'memories_v2',
        'memories_extensions',
        'sqlite',
        'pets',
        'dictation-history',
        'plugins/cache',
        'plugins/.plugin-appserver',
        '.tmp',
      ].map((name) => join(root, name)),
    ),
    ...['brain', 'conversations', 'annotations', 'media_cas', 'plugin_data', 'bin'].map((name) =>
      join(agyHome, name),
    ),
    ...['Code', 'Code - Insiders'].flatMap((name) =>
      [
        'agent-host',
        'agentSessionData',
        'User/workspaceStorage',
        'User/History',
        'User/globalStorage/emptyWindowChatSessions',
        'Backups',
      ].map((path) => join(support, name, path)),
    ),
    ...[defaultCopilotHome, copilotHome].flatMap((root) =>
      [
        'session-state',
        'command-history-state',
        'worktrees',
        'installed-plugins',
        'plugin-data',
      ].map((name) => join(root, name)),
    ),
    ...(selected.has('Codex')
      ? [...new Set([defaultCodexHome, codexHome])].flatMap((path) => sqliteHomes(path, userHome))
      : []),
  ];

  function add(app: App, path: string, kind: Target['kind'] = 'directory', stale = false) {
    targets.push({ app, path, kind, stale });
  }
  function children(root: string, kind: Target['kind'], pattern?: RegExp) {
    try {
      return directoryChildren(root)
        .filter((entry) => (kind === 'directory' ? entry.isDirectory() : entry.isFile()))
        .filter((entry) => !pattern || pattern.test(entry.name))
        .map((entry) => join(root, entry.name));
    } catch (error) {
      warn(`跳过目录 ${root}（${message(error)}）`);
      return [];
    }
  }
  function addBrowser(app: App, root: string) {
    for (const name of browserCaches) add(app, join(root, name));
  }
  function addElectron(app: App, root: string) {
    addBrowser(app, root);
    for (const name of ['Crashpad', 'sentry']) add(app, join(root, name));
    for (const profile of children(join(root, 'Partitions'), 'directory')) addBrowser(app, profile);
  }

  if (selected.has('Codex')) {
    add('Codex', join(codexHome, 'cache'));
    add('Codex', join(codexHome, 'log'));
    add('Codex', join(codexHome, 'models_cache.json'), 'file');
    add('Codex', join(logs, 'com.openai.codex'));
    for (const root of [join(support, 'Codex'), join(caches, 'Codex')]) {
      for (const profile of [root, join(root, 'Default'), join(root, 'codex-browser-app')]) {
        addBrowser('Codex', profile);
        for (const partition of children(join(profile, 'Partitions'), 'directory', /^codex-/)) {
          addBrowser('Codex', partition);
        }
      }
    }
    for (const name of ['Crashpad', 'sentry', 'component_crx_cache', 'extensions_crx_cache']) {
      add('Codex', join(support, 'Codex', name));
    }
    for (const path of children(codexHome, 'file', /^\.\.codex-global-state\.json.*\.tmp-/)) {
      add('Codex', path, 'file', true);
    }

    const temp = Bun.spawnSync(['/usr/bin/getconf', 'DARWIN_USER_TEMP_DIR'], { stderr: 'ignore' });
    const tempPath = temp.stdout.toString().trim();
    if (temp.success && isAbsolute(tempPath) && tempPath !== '/') {
      const root = realpathSync(tempPath);
      add('Codex', join(root, 'openai-docs-cache'));
      for (const path of children(root, 'directory', /^codex-review-objects-/)) add('Codex', path);
    }

    if (values['include-plugin-caches']) {
      for (const path of children(
        join(codexHome, 'plugins/.remote-plugin-install-staging'),
        'directory',
      )) {
        add('Codex', path, 'directory', true);
      }
    }
    if (values['include-runtime-caches']) {
      for (const path of children(codexRuntimes, 'directory', /^codex-runtime-install-/)) {
        add('Codex', path, 'directory', true);
      }
    }
  }

  if (selected.has('ChatGPT')) {
    // Native macOS client: only the URL cache payload, never its application support container.
    add('ChatGPT', join(caches, 'com.openai.chat/fsCachedData'));
    for (const base of [support, caches]) addElectron('ChatGPT', join(base, 'ChatGPT'));
    add('ChatGPT', join(logs, 'com.openai.chat'));
  }

  if (selected.has('OpenCode')) {
    const cacheRoot = absolutePath(
      process.env.XDG_CACHE_HOME || join(userHome, '.cache'),
      userHome,
      'XDG_CACHE_HOME',
    );
    const dataRoot = absolutePath(
      process.env.XDG_DATA_HOME || join(userHome, '.local/share'),
      userHome,
      'XDG_DATA_HOME',
    );
    const data = join(dataRoot, 'opencode');
    for (const name of ['storage', 'snapshot', 'auth.json', 'opencode.db', 'bin']) {
      protectedRoots.push(join(data, name));
    }
    for (const base of [support, caches])
      addElectron('OpenCode', join(base, 'ai.opencode.desktop'));
    for (const path of children(
      join(cacheRoot, 'opencode'),
      'file',
      /^models\.json(?:\.\d+\.\d+\.tmp)?$/,
    )) {
      add('OpenCode', path, 'file');
    }
    for (const path of children(join(data, 'log'), 'file', /\.log(?:\.\d+)?$/)) {
      add('OpenCode', path, 'file');
    }
  }

  if (selected.has('VSCode')) {
    for (const name of ['Code', 'Code - Insiders']) {
      const root = join(support, name);
      addElectron('VSCode', root);
      addElectron('VSCode', join(caches, name));
      add('VSCode', join(root, 'CachedData'));
      add('VSCode', join(root, 'CachedExtensionVSIXs'));
      const user = join(root, 'User');
      for (const profile of [user, ...children(join(user, 'profiles'), 'directory')]) {
        const storage = join(profile, 'globalStorage/github.copilot-chat');
        add('VSCode', join(storage, 'debug-logs'));
        for (const path of children(
          storage,
          'file',
          /^(?:command|setting)Embeddings-[\w.-]+\.json$/,
        )) {
          add('VSCode', path, 'file');
        }
      }
      for (const session of children(join(root, 'logs'), 'directory')) {
        for (const name of ['agenthost.log', 'agentHostTelemetry.log']) {
          add('VSCode', join(session, name), 'file');
        }
        for (const window of children(session, 'directory', /^window/)) {
          for (const name of ['GitHub.copilot', 'GitHub.copilot-chat']) {
            add('VSCode', join(window, 'exthost', name));
          }
        }
      }
    }
    add('VSCode', join(copilotHome, 'logs/extensions'));
    for (const path of children(join(copilotHome, 'logs'), 'file', /\.log$/)) {
      add('VSCode', path, 'file');
    }
    const copilotCache = absolutePath(
      process.env.COPILOT_CACHE_HOME || join(caches, 'copilot'),
      userHome,
      'COPILOT_CACHE_HOME',
    );
    for (const name of ['marketplaces', 'mcp-tools']) add('VSCode', join(copilotCache, name));
  }

  if (selected.has('Antigravity')) {
    for (const name of ['Antigravity', 'Antigravity IDE']) {
      addElectron('Antigravity', join(support, name));
      addElectron('Antigravity', join(caches, name));
      add('Antigravity', join(support, name, 'logs'));
      add('Antigravity', join(logs, name));
    }
    add('Antigravity', join(agyHome, 'cache/marketplaces'));
    add('Antigravity', join(agyHome, 'crashes'));
    add('Antigravity', join(agyCliHome, 'cache/CHANGELOG.md'), 'file');
  }

  return { targets, protectedRoots, codexHome, codexRuntimes, agyHome, agyCliHome };
}

function scanTarget(target: Target, protectedRoots: string[]) {
  const root = statIfPresent(target.path);
  if (!root) return undefined;
  physicalPath(target.path, root);
  if (!(target.kind === 'directory' ? root.isDirectory() : root.isFile())) {
    throw new Error(`缓存路径类型不符：${target.path}`);
  }
  if (lstatSync(dirname(target.path)).dev !== root.dev) {
    throw new Error(`缓存路径是挂载点：${target.path}`);
  }
  if (
    protectedRoots.some(
      (path) =>
        pathKey(target.path) === pathKey(path) ||
        pathInside(target.path, path) ||
        pathInside(path, target.path),
    )
  ) {
    throw new Error(`缓存路径与受保护数据重叠：${target.path}`);
  }
  const device = root.dev;
  const gpuCache = basename(target.path) === 'GPUPersistentCache';
  const entries: Entry[] = [];
  const cutoff = Date.now() - sevenDays;
  let bytes = 0;
  let fresh = false;

  // 保存后序快照，删除时仅处理已验证的条目，空目录最后移除。
  function visit(path: string, info: Stats) {
    // Chromium 用 SQLite 存放可重建的 GPU 着色器缓存。
    const gpuCacheDatabase =
      gpuCache &&
      /^(?:GPUCache|GraphiteDawnCache|DawnGraphiteCache|DawnWebGPUCache|GrShaderCache)\/[^/]+\/cache\.db(?:-(?:wal|shm|journal))?$/.test(
        path.slice(target.path.length + 1),
      );
    if (
      info.dev !== device ||
      info.uid !== uid ||
      !(info.isFile() || info.isDirectory()) ||
      (!gpuCacheDatabase && /\.(?:db|sqlite\d*|vscdb)(?:[-.].*)?$/i.test(basename(path)))
    ) {
      throw new Error(`缓存包含受保护或不安全的路径：${path}`);
    }
    if (target.stale && info.mtimeMs >= cutoff) {
      fresh = true;
      return;
    }
    if (info.isDirectory()) {
      physicalPath(path, info);
      for (const name of readdirSync(path)) {
        const child = join(path, name);
        visit(child, lstatSync(child));
        if (fresh) return;
      }
    } else {
      bytes += info.size;
    }
    entries.push({ path, info });
  }
  visit(target.path, root);
  if (!fresh) return { root, entries, bytes, cutoff };
}

function processTable(column: 'comm' | 'args') {
  const processes = new Map<number, string>();
  const unavailable = '无法读取当前用户的进程列表，请从 macOS 终端运行';
  try {
    const result = Bun.spawnSync(
      ['/bin/ps', '-ww', '-x', '-U', String(uid), '-o', 'pid=', '-o', `${column}=`],
      {
        stderr: 'ignore',
      },
    );
    if (result.success) {
      for (const line of result.stdout.toString().split('\n')) {
        const fields = /^\s*(\d+)\s+(.+)$/.exec(line);
        if (fields?.[2]) processes.set(Number(fields[1]), fields[2].trim());
      }
    }
  } catch (error) {
    throw new Error(unavailable, { cause: error });
  }
  if (!processes.has(process.pid)) throw new Error(unavailable);
  return processes;
}

function runningApps(
  selected: Set<App>,
  { codexHome, codexRuntimes, agyHome, agyCliHome }: ReturnType<typeof discover>,
) {
  const processes = processTable('comm');
  const argumentsByPid =
    selected.has('OpenCode') || selected.has('VSCode')
      ? processTable('args')
      : new Map<number, string>();
  const running = new Map<App, number[]>();
  for (const [pid, executable] of processes) {
    const name = basename(executable).toLowerCase();
    const args = /^(node|bun)$/.test(name) ? (argumentsByPid.get(pid) ?? '') : '';
    const codexPlugin = ['plugins/cache', 'plugins/.plugin-appserver'].some((path) =>
      pathInside(executable, join(codexHome, path)),
    );
    // Chrome 扩展宿主由 Chrome 启动，并存放在受保护的插件目录中。
    const chromeExtensionHost =
      name === 'chatgpt for chrome' &&
      pathInside(executable, join(codexHome, 'plugins/cache/openai-bundled/chrome'));
    const matches: Record<App, boolean> = {
      Codex:
        /\/(?:ChatGPT|Codex|CodexCLI)\.app\/Contents\//i.test(executable) ||
        /^(?:chatgpt|codex(?:-.+)?)$/.test(name) ||
        pathInside(executable, codexRuntimes) ||
        (codexPlugin && name !== 'extension-host' && !chromeExtensionHost),
      ChatGPT:
        /\/ChatGPT(?: Classic)?\.app\/Contents\//i.test(executable) ||
        (!chromeExtensionHost && /^chatgpt(?:$|[ -]|helper)/.test(name)),
      OpenCode:
        /\/OpenCode\.app\/Contents\//i.test(executable) ||
        /^opencode(?:$|[ -])/.test(name) ||
        /(?:\/|\s)opencode-ai\/bin\/opencode(?:\s|$)/.test(args),
      VSCode:
        /\/Visual Studio Code(?: - Insiders)?\.app\/Contents\//i.test(executable) ||
        /^(?:code(?: - insiders)?|(?:github-)?copilot(?:-.+)?)$/.test(name) ||
        /(?:\/|\s)@github\/copilot(?:\/|\s|$)/.test(args),
      Antigravity:
        /\/Antigravity(?: IDE)?\.app\/Contents\//i.test(executable) ||
        /^(?:agy|antigravity(?:-.+)?)$/.test(name) ||
        pathInside(executable, agyHome) ||
        pathInside(executable, agyCliHome),
    };
    for (const app of selected) {
      if (!matches[app]) continue;
      let pids = running.get(app);
      if (!pids) running.set(app, (pids = []));
      pids.push(pid);
    }
  }
  return [...running].map(([app, pids]) => `${app}（PID ${pids.join(', ')}）`).join('、');
}

function sameEntry(current: Stats, previous: Stats) {
  return (
    current.dev === previous.dev &&
    current.ino === previous.ino &&
    current.isFile() === previous.isFile() &&
    current.isDirectory() === previous.isDirectory()
  );
}

function message(error: unknown) {
  return error instanceof Error ? error.message : String(error);
}

function size(bytes: number) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 ** 2) return `${(bytes / 1024).toFixed(1)} KiB`;
  if (bytes >= 1024 ** 3) return `${(bytes / 1024 ** 3).toFixed(2)} GiB`;
  return `${(bytes / 1024 ** 2).toFixed(2)} MiB`;
}

async function main() {
  const options = readOptions();
  if (options.values.help) return console.log(help);
  if (process.platform !== 'darwin' || !uid) throw new Error('请以普通用户身份在 macOS 运行');
  const userHome = absolutePath(homedir(), '', '用户目录');
  let warnings = 0;
  let logFd: number | undefined;
  function output(line: string, warning = false) {
    if (warning) console.warn(line);
    else console.log(line);
    if (logFd !== undefined) writeSync(logFd, `${line}\n`);
  }
  function warn(line: string) {
    warnings++;
    output(line, true);
  }

  const layout = discover(userHome, options, warn);
  const seen = new Set<string>();
  const candidates = layout.targets
    .flatMap((target) => {
      const key = pathKey(target.path);
      if (seen.has(key)) return [];
      seen.add(key);
      try {
        const scan = scanTarget(target, layout.protectedRoots);
        return scan ? [{ target, root: scan.root, bytes: scan.bytes }] : [];
      } catch (error) {
        warn(`跳过 ${target.app} ${target.path}（${message(error)}）`);
        return [];
      }
    })
    .sort((a, b) => b.bytes - a.bytes);

  output(`AI 应用缓存预览 · ${[...options.selected].join('、')}`);
  for (const { target, bytes } of candidates)
    output(`${size(bytes)}  [${target.app}]  ${target.path}`);
  output(
    `共 ${candidates.length} 项，估算 ${size(candidates.reduce((sum, item) => sum + item.bytes, 0))}。`,
  );
  if (!candidates.length) {
    if (warnings && !options.preview) process.exitCode = 1;
    return;
  }

  try {
    const running = runningApps(options.selected, layout);
    if (running) throw new Error(`请退出选中的应用和 CLI 后再清理：${running}`);
  } catch (error) {
    if (!options.preview) throw error;
    output(message(error), true);
  }
  if (options.preview) return;
  if (!options.values.yes) {
    if (!process.stdin.isTTY) return output('请在交互式终端确认，或传入 --yes。');
    const prompt = createInterface({ input: process.stdin, output: process.stdout });
    try {
      const answer = await prompt.question('清理以上缓存？[y/N] ');
      if (!/^y(?:es)?$/i.test(answer.trim())) return output('已取消清理。');
    } finally {
      prompt.close();
    }
    const running = runningApps(options.selected, layout);
    if (running) throw new Error(`请退出选中的应用和 CLI 后再清理：${running}`);
  }

  const logsRoot = join(userHome, 'Library/Logs');
  physicalPath(dirname(logsRoot), lstatSync(dirname(logsRoot)));
  const logDirectory = join(logsRoot, 'ai-app-cache-cleanup');
  // 先检查 Logs，避免 mkdir 经过链接写入其他位置。
  mkdirSync(logsRoot, { recursive: true, mode: 0o700 });
  physicalPath(logsRoot, lstatSync(logsRoot));
  mkdirSync(logDirectory, { recursive: true, mode: 0o700 });
  physicalPath(logDirectory, lstatSync(logDirectory));
  const logPath = join(
    logDirectory,
    `${new Date().toISOString().replaceAll(':', '-')}-${process.pid}.log`,
  );
  logFd = openSync(logPath, 'wx', 0o600);
  try {
    output(`开始清理 ${[...options.selected].join('、')}`);
    let removedBytes = 0;
    let removedTargets = 0;
    for (const candidate of candidates) {
      const { target } = candidate;
      try {
        const scan = scanTarget(target, layout.protectedRoots);
        if (!scan || !sameEntry(scan.root, candidate.root)) {
          warn(`跳过预览后已变动的路径：${target.path}`);
          continue;
        }
        let errors = 0;
        let targetBytes = 0;
        for (const { path, info } of scan.entries) {
          try {
            const current = lstatSync(path);
            physicalPath(path, current);
            if (
              !sameEntry(current, info) ||
              (target.stale && current.isFile() && current.mtimeMs >= scan.cutoff)
            ) {
              throw new Error('条目在清理期间变化');
            }
            if (current.isDirectory()) rmdirSync(path);
            else {
              unlinkSync(path);
              targetBytes += current.size;
            }
          } catch (error) {
            errors++;
            if (errors <= 5) warn(`无法移除 ${path}（${message(error)}）`);
          }
        }
        removedBytes += targetBytes;
        if (!errors) removedTargets++;
        output(
          `${errors ? `部分清理，${errors} 个条目未移除` : '已清理'} [${target.app}] ${target.path}（${size(targetBytes)}）`,
        );
      } catch (error) {
        warn(`跳过 ${target.app} ${target.path}（${message(error)}）`);
      }
    }
    output(`已完整清理 ${removedTargets} 项，移除文件合计 ${size(removedBytes)}。`);
    output(`日志 ${logPath}`);
    if (warnings) process.exitCode = 1;
  } finally {
    closeSync(logFd);
    logFd = undefined;
  }
}

try {
  await main();
} catch (error) {
  console.error(message(error));
  process.exitCode = 1;
}
