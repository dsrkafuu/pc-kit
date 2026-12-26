'use strict';

// Node.js 22+ | node kook-patcher.cjs status|apply|restore
const fs = require('node:fs');
const path = require('node:path');
const { createHash, randomUUID } = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { Script } = require('node:vm');
const assert = require('node:assert/strict');
const { createPanel, enabled, filterTools } = require('./settings-panel.cjs');

/** @param {Buffer} bytes */
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const marker = '/* KOOK-Quiet v';

// 两个 GET 实现的前两个参数都是相对路径、查询参数。其他请求原样交还。
/** @param {string} url @param {{position?: number, promotion_code?: string}} [query] */
function quietAds(url, query) {
  if (url === '/api/v3/ad/list' && query?.position === 24)
    return Promise.resolve({ code: 0, data: { items: [] } });
  if (url !== '/api/v3/ad-placement/list' && url !== '/v3/ad-placement/list') return;
  // 频道横幅、房间轮播、退频、进房、开屏、商城自动弹窗、播放中心、表情、发现、点赞列表。
  if (!query?.promotion_code && /** @type {(number | undefined)[]} */ ([2,3,4,5,6,7,9,10,11,13]).includes(query?.position))
    return Promise.resolve({ code: 0, data: [] });
}

// 语音面板的推广卡片。状态 2 展示广告描述，3/4/8 分别是进行中、待领奖和待绑定。
/** @param {{data?: {status?: number}[]}} result */
function filterVoiceOffers(result) {
  if (!Array.isArray(result?.data)) return result;
  return { ...result, data: result.data.filter(task => task?.status !== 2) };
}

/**
 * @typedef {{offset: string, size: number, integrity?: unknown, unpacked?: boolean, link?: string, files?: never}} ArchiveFile
 * @typedef {{files: Record<string, ArchiveFile | ArchiveDirectory>}} ArchiveDirectory
 * @typedef {{key: string, item: ArchiveFile, bytes: Buffer}} ArchiveEntry
 * @param {Buffer} data
 */
function parseAsar(data) {
  const start = 8 + data.readUInt32LE(4);
  const header = JSON.parse(data.toString('utf8', 16, 16 + data.readUInt32LE(12)));
  /** @type {ArchiveEntry[]} */
  const entries = [];
  /** @param {ArchiveDirectory} dir @param {string} prefix */
  function walk(dir, prefix) {
    for (const [name, item] of Object.entries(dir.files)) {
      const key = prefix + name;
      if (item.files) walk(item, key + '/');
      else if (!item.unpacked && !item.link) {
        const offset = start + Number(item.offset);
        const bytes = data.subarray(offset, offset + item.size);
        assert.equal(bytes.length, item.size, key);
        entries.push({ key, item, bytes });
      }
    }
  }
  walk(header, '');
  entries.sort((a, b) => Number(a.item.offset) - Number(b.item.offset));
  return { header, entries };
}

/** @param {string} js @param {string} from @param {string} to */
function replaceOnce(js, from, to) {
  assert(js.split(from).length === 2, 'KOOK 界面结构已变化，无法定位 ' + from.slice(0, 42));
  return js.replace(from, () => to);
}

/** @param {string} js @param {string} chunk */
function quietNavigation(js, chunk) {
  if (chunk === 'index') {
    // 只改根路由，保留手动进入发现页、搜索和活动深链。
    return replaceOnce(js, 'key:"root",exact:!0,redirectTo:"/discover"',
      'key:"root",exact:!0,redirectTo:"/home/friend/online"');
  }
  if (chunk === '7478') {
    assert(js.includes('function eO(){let e=(0,eU.p)("Guild","TeamMatchEntry")'), '组队工具入口已变更');
    js = replaceOnce(js, 'C&&a.createElement(eT,null),C&&a.createElement(eO,null)',
      'C&&a.createElement(eT,null)');
    // 商城图标固定为原生静态图标，保留鼠标提示、手动打开和商城内部福利。
    js = replaceOnce(js, 'C=t||i||m,y=Q;', 'C=!1,y=Q;');
    return replaceOnce(js, 'i&&i.content&&i.content.desc&&i.id!=d&&(_=!0),l&&(_=!1)', '_=!1');
  }
  if (chunk === '9875') {
    return replaceOnce(js, 'return O?E=O:E||(E=w),l.createElement("div",{className:"user-setting-menu-list"}',
      'return E=null,l.createElement("div",{className:"user-setting-menu-list"}');
  }
  if (chunk === '7723') {
    // 发现页菜单的推广标签，不提交已读回执，不改私信和频道通知。
    const skip = 'Number(e.show_type)===106&&e.show_key==="discover_page_tips"';
    js = replaceOnce(js, 'this.mail_list=(e.data.items||[]).map(',
      'this.mail_list=(e.data.items||[]).filter(e=>!(' + skip + ')).map(');
    return replaceOnce(js, 'addMail(e){this.mail_list.findIndex(',
      'addMail(e){if(' + skip + ')return;this.mail_list.findIndex(');
  }
  return js;
}

/** @param {string} js @param {string} chunk */
function addQuietControls(js, chunk) {
  if (chunk === '7478') {
    const start = 'let u=c.default.label("[memoryWarning]")';
    assert(js.includes('a=n(96540)'), '标题栏 React 模块已变化');
    // v4 校验要求注入的函数逐字节相同，剔除单行类型注释以兼容已有备份。
    const panelSource = createPanel.toString().replace(/^ +\/\*\* @(type|param) [^\n]*\*\/\n/gm, '');
    js = replaceOnce(js, start, 'const QuietPanel=(' + panelSource + ')(a,' + enabled + ');' + start);
    return replaceOnce(js, 'C&&a.createElement(eT,null)',
      'C&&a.createElement(eT,null),C&&a.createElement(QuietPanel,null)');
  }
  if (chunk === '7723') {
    const sound = 'if(null==p?void 0:p.filePath){let e=function(){try{var e;let t=n(73729)';
    return replaceOnce(js, sound,
      'if((p?.filePath?.endsWith?.("/audio/new-order.mp3")||p?.filePath?.endsWith?.("/audio/order_remind.mp3"))' +
      '&&(' + enabled + ')("orders"))return Promise.resolve();' + sound);
  }
  return js;
}

/** @param {Buffer} data */
function patch(data, version = 4) {
  // Remove the JSDoc array cast to preserve the exact source of installed v1–v4 handlers.
  const adSource = quietAds.toString().replace(/\/\*\* @type [^\n]*? \*\/ \((\[[\d,]+\])\)/, '$1');
  const { header, entries } = parseAsar(data);
  const changed = new Set();
  for (const entry of entries) {
    const nav = /^webapp\/build\/static\/js\/(7478|9875|7723)\.[a-f0-9]+(?:\.chunk)?\.js$/.exec(entry.key);
    if (version >= 3 && nav?.[1]) {
      assert(!entry.item.integrity && !changed.has(nav[1]), '无法识别界面脚本');
      let js = quietNavigation(entry.bytes.toString('utf8'), nav[1]);
      if (version >= 4) js = addQuietControls(js, nav[1]);
      new Script(js, { filename: entry.key });
      entry.bytes = Buffer.from(js);
      changed.add(nav[1]);
      continue;
    }
    const match = /^webapp\/build\/static\/js\/(index|9383|1422|toolbar)\.[a-f0-9]+\.js$/.exec(entry.key);
    if (!match?.[1]) continue;
    const chunk = match[1];
    assert(!entry.item.integrity && !changed.has(chunk), '无法识别资源格式');
    let js = entry.bytes.toString('utf8');
    assert(!js.includes(marker), '检测到补丁标记，请检查原始备份');
    const legacy = chunk === 'index' || chunk === '9383';
    const target = legacy
      ? /get:\(e,t,n\)=>(\w+\(e,r\.N\.get,t,n\))(?=,post:)/g
      : /get:\(e,t,([nr])\)=>(\w+\(e,"GET",t,\1\))(?=,getGuildListWithRetry:)/g;
    const hits = [...js.matchAll(target)];
    assert.equal(hits.length, 1, 'GET 实现已变更 ' + chunk);
    assert(hits[0]);
    const [params, request] = hits[0][0].split('=>');
    let handler = request;
    if (version >= 2 && !legacy) {
      // 仅处理 voice_panel 服务的普通房间和派对场景。保留主程序任务中心的数据。
      handler = '(e==="/api/v3/promotion/console-center"&&t?.scenes==="1,6"?' +
        request + '.then(' + filterVoiceOffers.toString() + '):' + request + ')';
      if (version >= 4) {
        handler = '(e==="/api/v3/toolbar/index"&&(' + enabled + ')("accelerator")?' +
          request + '.then(' + filterTools + '):' + handler + ')';
      }
    }
    js = js.replace(target, () => params + '=>' + marker + version + ' */(' +
      adSource + ')(e,t)??' + handler);
    if (legacy) {
      const call = 'this._buildAdBoxNode(),';
      assert(js.split(call).length === 2 && js.includes('newGuildLeftTop'), '横幅布局已变更');
      js = js.replace(call, '');
    }
    if (version >= 3) js = quietNavigation(js, chunk);
    new Script(js, { filename: entry.key });
    entry.bytes = Buffer.from(js);
    changed.add(chunk);
  }
  assert.equal(changed.size, version >= 3 ? 7 : 4, 'KOOK 资源已更新，未写入。请重新适配。');
  let offset = 0;
  for (const { item, bytes } of entries) {
    item.offset = String(offset);
    item.size = bytes.length;
    offset += bytes.length;
  }
  // ASAR 的 JSON 头按 4 字节对齐，未打包的二进制依然使用原目录。
  const json = Buffer.from(JSON.stringify(header));
  const buf = Buffer.alloc(16 + Math.ceil(json.length / 4) * 4);
  [4, buf.length - 8, buf.length - 12, json.length].forEach((n, i) => buf.writeUInt32LE(n, 4*i));
  json.copy(buf, 16);
  const result = Buffer.concat([buf, ...entries.map(e => e.bytes)]);
  const check = parseAsar(result).entries;
  assert(check.length === entries.length && check.every((e,i) =>
    e.key === entries[i]?.key && e.bytes.equals(entries[i].bytes)), '打包校验失败');
  return result;
}

/** @param {string} file @param {string} action */
function update(file, action) {
  assert(['apply','status','restore'].includes(action), '用法: node kook-patcher.cjs status|apply|restore');
  const backup = file + '.quiet-original';
  const current = fs.readFileSync(file);
  const original = fs.existsSync(backup) ? fs.readFileSync(backup) : current;
  const installed = !current.equals(original);
  if (action === 'restore' && !installed) {
    assert(!current.includes(marker), '缺少原始备份，无法恢复');
    return console.log('当前为原版');
  }
  const modified = patch(original);
  const latest = current.equals(modified);
  if (installed && !latest) {
    const previous = [3,2,1].find(n => current.includes(marker + n + ' */'));
    assert(previous, '未识别的补丁版本，请检查备份');
    assert(current.equals(patch(original, previous)), '当前文件与备份不匹配，已停止，未覆盖任何文件');
  }
  console.log(file, latest ? '已应用 v4' : installed ? '已应用旧版，可升级' : '未应用', hash(current));
  if (action === 'status' || (action === 'apply' && latest)) return;
  const running = execFileSync('tasklist.exe', ['/FI','IMAGENAME eq KOOK.exe','/FO','CSV','/NH'],
    { windowsHide: true }).toString();
  assert(!/^"KOOK\.exe",/im.test(running), '请先从托盘完全退出 KOOK');
  const next = action === 'apply' ? modified : original;
  const temp = file + '.' + randomUUID() + '.tmp';
  try {
    fs.writeFileSync(temp, next, {flag:'wx', flush:true});
    assert(fs.readFileSync(temp).equals(next), '写入校验失败');
    if (!fs.existsSync(backup)) fs.copyFileSync(file, backup, fs.constants.COPYFILE_EXCL);
    assert(fs.readFileSync(backup).equals(original), '备份校验失败');
    assert(fs.readFileSync(file).equals(current), 'KOOK 文件已变更');
    fs.renameSync(temp, file);
  } finally {
    if (fs.existsSync(temp)) fs.unlinkSync(temp);
  }
  console.log(action === 'apply' ? '已应用，备份 ' + backup : '已恢复原版', hash(next));
}

if (require.main === module) {
  try {
    assert(process.env.USERPROFILE, '找不到当前用户目录');
    const root = path.join(process.env.USERPROFILE, 'AppData/Local/KOOK');
    const versions = fs.readdirSync(root).filter(v => /^app-\d+(\.\d+)+$/.test(v))
      .sort((a,b) => b.localeCompare(a, 'en', {numeric:true}));
    assert(versions[0], '找不到 KOOK');
    update(path.join(root, versions[0], 'resources/app.asar'), process.argv[2] || 'status');
  } catch (error) {
    console.error(error instanceof Error ? error.message : String(error));
    process.exitCode = 1;
  }
}
module.exports = { update, parseAsar, quietAds };
