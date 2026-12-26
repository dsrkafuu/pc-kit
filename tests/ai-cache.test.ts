import { expect, test } from 'bun:test';
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

const windows = process.platform === 'win32';
const apps = ['ChatGPT', 'VSCode', 'Antigravity', 'OpenCode'];
const macScript = resolve('macos/cleanup-ai-app-cache.ts');

test('macOS CLI accepts four profiles and the Codex alias and rejects retired names', () => {
  for (const [names, valid] of [
    [apps.join(','), true],
    ['Codex', true],
    ['agy,copilot', true],
    ['Claude', false],
    ['DSH', false],
  ] as const) {
    const result = Bun.spawnSync([process.execPath, macScript, '--app', names, '--help']);
    expect(result.success).toBe(valid);
  }
});

test.skipIf(!windows && process.platform !== 'darwin')(
  'preview selects only the requested cache paths',
  () => {
    mkdirSync('.temp', { recursive: true });
    const home = mkdtempSync(resolve('.temp/ai-cache-'));
    const roaming = windows ? 'Roaming' : 'Library/Application Support';
    const chat = windows
      ? 'Local/Packages/OpenAI.ChatGPT-Desktop_fixture/LocalCache/Roaming/ChatGPT/Cache'
      : 'Library/Caches/com.openai.chat/fsCachedData';
    const desktop = [
      chat,
      windows
        ? 'Local/Packages/OpenAI.Codex_fixture/LocalCache/Roaming/Codex/web/Codex/Default/Cache'
        : 'Library/Application Support/Codex/Default/Cache',
      windows
        ? 'Local/Packages/OpenAI.Codex_fixture/LocalCache/Local/Codex/Logs'
        : 'Library/Logs/com.openai.codex',
    ];
    const targets = [
      ...desktop,
      roaming + '/Code/CachedData',
      roaming + '/Code - Insiders/GPUCache',
      '.copilot/logs/cli.log',
      roaming + '/Antigravity/Partitions/hub/Code Cache',
      '.gemini/antigravity/cache/marketplaces',
      '.cache/opencode/models.json',
      '.cache/opencode/models.json.111.222.tmp',
      '.local/share/opencode/log/opencode.log',
      roaming + '/ai.opencode.desktop/Cache',
    ];
    const keep = [
      '.codex/cache/data',
      '.codex/log/cli.log',
      '.codex/models_cache.json',
      '.codex/plugins/.remote-plugin-install-staging/pkg/file',
      '.cache/codex-runtimes/codex-runtime-install-test/file',
      'tmp/openai-docs-cache/file',
      'tmp/codex-review-objects-test/file',
      'Local/Packages/OpenAI.Codex_fixture/LocalCache/Local/Microsoft/vscode-cpptools/ipch/file',
      '.codex/sessions/thread.jsonl',
      '.codex/auth.json',
      '.copilot/session-state/session.json',
      roaming + '/Code/User/workspaceStorage/state.vscdb',
      roaming + '/Code/Cache/unknown.db',
      roaming + '/Antigravity/Local Storage/site',
      '.gemini/antigravity/conversations/data',
      '.local/share/opencode/auth.json',
      '.local/share/opencode/opencode.db',
      '.local/share/opencode/log/notes.txt',
      '.cache/opencode/node_modules/pkg/index.js',
      '.cache/opencode/models.json.user.tmp',
      roaming + '/ChatGPT/IndexedDB/messages',
      roaming + '/Claude/Cache/file',
      roaming + '/@deepseek-ai/dsh-desktop/Cache/file',
    ];
    const env = {
      ...process.env,
      HOME: home,
      USERPROFILE: home,
      APPDATA: join(home, roaming),
      LOCALAPPDATA: join(home, 'Local'),
      TEMP: join(home, 'tmp'),
      TMP: join(home, 'tmp'),
      CODEX_HOME: join(home, '.codex'),
      CODEX_SQLITE_HOME: join(home, '.codex/sqlite'),
      COPILOT_HOME: join(home, '.copilot'),
      COPILOT_CACHE_HOME: join(home, 'copilot-cache'),
      XDG_CACHE_HOME: join(home, '.cache'),
      XDG_DATA_HOME: join(home, '.local/share'),
    };
    function preview(app?: string) {
      const cmd = windows
        ? [
            'pwsh',
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            '& ./windows/cleanup-ai-app-cache.ps1 -WhatIf ' +
              (app ? '-App ' + app : '') +
              ' | Out-String -Width 4096',
          ]
        : [process.execPath, macScript, '--dry-run', ...(app ? ['--app', app] : [])];
      const result = Bun.spawnSync(cmd, { env });
      if (!result.success) throw new Error(result.stderr.toString() || result.stdout.toString());
      return result.stdout
        .toString()
        .split(/\r?\n/)
        .filter((line) =>
          windows
            ? /^(ChatGPT|Codex|VSCode|Antigravity|OpenCode)\s+.*\s\d+[.,]\d+\s+[A-Z]:\\/i.test(line)
            : /\[\w+\]\s+\//.test(line),
        )
        .map((line) => line.trimEnd());
    }
    try {
      mkdirSync(env.TEMP);
      mkdirSync(env.LOCALAPPDATA, { recursive: true });
      const files = [
        ...keep,
        ...targets.map((path) => (/\.(log|json|tmp)$/.test(path) ? path : path + '/file')),
      ];
      for (const file of files) {
        mkdirSync(dirname(join(home, file)), { recursive: true });
        writeFileSync(join(home, file), 'fixture');
      }
      const rows = preview().filter((line) => line.includes(home));
      expect(rows).toHaveLength(targets.length);
      for (const target of targets) {
        expect(rows.some((line) => line.endsWith(join(home, target)))).toBe(true);
      }
      for (const app of ['ChatGPT', 'Codex', 'ChatGPT,Codex']) {
        const merged = preview(app);
        expect(merged).toHaveLength(desktop.length);
        for (const path of desktop) {
          expect(
            merged.some(
              (row) => /^(?:ChatGPT\s|.*\[ChatGPT\])/.test(row) && row.endsWith(join(home, path)),
            ),
          ).toBe(true);
        }
      }
      const selected = preview('OpenCode');
      expect(selected).toHaveLength(4);
      expect(selected.every((line) => line.includes('OpenCode'))).toBe(true);
      for (const file of files) expect(existsSync(join(home, file))).toBe(true);
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  },
  30000,
);
