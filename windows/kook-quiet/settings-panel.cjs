'use strict';

// 下面的函数会以源码形式打包进客户端。只依赖传入的 React 和浏览器 API。
/** @param {string} key */
function enabled(key) {
  try { return localStorage.getItem('kook-quiet.' + key) !== 'off'; }
  catch { return true; }
}

/** @param {{data?: Record<string, unknown>}} result */
function filterTools(result) {
  if (!result?.data) return result;
  const data = { ...result.data };
  // 当前客户端工具 1 为分享画面，2 为加速器，0 为更多工具。
  for (const key of ['offen_use_tools', 'pin_tools', 'all_tools']) {
    if (Array.isArray(data[key])) data[key] = data[key].filter(item => Number(item?.id) !== 2);
  }
  return { ...result, data };
}

/**
 * @typedef {[key: string, label: string, selector: string]} PanelOption
 * @typedef {{ stopPropagation(): void }} PanelEvent
 * @typedef {{ onClick?: (e: PanelEvent) => void, onDoubleClick?: (e: PanelEvent) => void, [key: string]: unknown }} Props
 * @param {{
 *   Fragment: symbol,
 *   createElement: (tag: string | symbol, props: Props | null, ...children: unknown[]) => unknown,
 *   useRef: (initial: null) => { current: HTMLElement },
 *   useState: <T>(initial: T | (() => T)) => [T, (value: T) => void],
 *   useEffect: (effect: () => () => void, deps: unknown[]) => void
 * }} React
 * @param {(key: string) => boolean} enabled
 */
function createPanel(React, enabled) {
  const h = React.createElement;
  /** @type {[string, PanelOption[]][]} */
  const groups = [
    ['组队与小游戏', [
      ['recruit', '成员列表的组队招募', '.team-summary'],
      ['invite', '频道组队倒计时', '.team-channel-hint'],
      ['games', '语音麦位的小游戏推荐', [
        '.voice-mini-game-card:is(.is-guide,.is-preview)',
        '.flex-host-item:has(> .voice-mini-game-card:is(.is-guide,.is-preview))',
        '.stage-row:has(> .flex-host-item > .voice-mini-game-card:is(.is-guide,.is-preview)):not(:has(> .flex-host-item > :not(.voice-mini-game-card.is-guide,.voice-mini-game-card.is-preview)))'
      ].join(',')],
      ['gameButtons', '聊天和语音栏的小游戏入口', '.mini-game-entry']
    ]],
    ['推广与升级', [
      ['upsell', '分享画面、直播和语音升级提示',
        '.ssd-upgrade-entry,.buff-hq-tooltip__cta,.golive-self-upgrade-icon,[data-for="audience-box-tooltip"]:has(> .golive-self-upgrade-icon)'],
      ['accelerator', '加速器推广和工具入口', [
        '.user-setting-menu-list .menu-inner-button',
        '.user-setting-mf-panel:has(> .user-setting-mf-toolbox-form .app-tool-item .app-tool-logo > svg[viewBox="0 0 48 48"])',
        '.bar-kook-booster', '.tool-item:has(> img[src*="toolitem-xunyou-"])',
        '.panel-tool-item:has(img[src*="tool-panel-xunyou-"])'
      ].join(',')],
      ['recorder', '录音面板横幅', '.recording-ctrl-panel-banner']
    ]],
    ['声音与特效', [
      ['orders', '陪玩新订单和提醒音', ''],
      ['gifts', '送礼动画', '.gift-canvas,.gift-play-item,.radio-guild-gift-canvas']
    ]]
  ];
  const rows = groups.flatMap(group => group[1]);
  const styles = `
    #kq-trigger{cursor:pointer;padding:0;border:0;background:transparent;-webkit-app-region:no-drag}
    #kq-trigger:hover,#kq-trigger[aria-expanded=true]{color:var(--color-brand-active,#65ad23);background:rgba(120,180,65,.12)}
    #kq-panel{position:fixed;inset:44px 12px auto auto;margin:0;width:min(324px,calc(100vw - 24px));
      max-height:calc(100vh - 60px);overflow:auto;overscroll-behavior:contain;box-sizing:border-box;
      color:var(--color-text-primary,#2e303a);background:var(--color-bg-elevated,#fff);
      border:1px solid rgba(128,135,150,.2);border-radius:14px;box-shadow:0 10px 40px #0d172329,0 2px 6px #0d17230a;
      font:13px/1.5 "Microsoft YaHei UI",sans-serif;text-align:left;white-space:normal;-webkit-app-region:no-drag}
    #kq-panel:not(:popover-open){display:none}
    #kq-panel:popover-open{display:block;padding:0}
    #kq-panel header,#kq-panel button{display:flex;align-items:center;justify-content:space-between;gap:8px}
    #kq-panel header{padding:13px 14px 10px 18px;font-size:15px;font-weight:600}
    #kq-panel button{cursor:pointer;font:inherit;color:inherit;border:0;background:none;
      padding:8px;border-radius:7px;text-align:left;width:100%;-webkit-app-region:no-drag}
    #kq-panel button:hover{background:rgba(127,135,145,.1)}
    #kq-panel button:focus-visible,#kq-trigger:focus-visible{outline:2px solid var(--color-brand-primary,#7acc35)}
    #kq-panel header button{width:26px;height:26px;justify-content:center;padding:0;color:var(--color-text-secondary);font-size:18px}
    #kq-panel section{padding:8px 10px;border-top:1px solid rgba(127,135,145,.16)}
    #kq-panel h3,#kq-panel footer{margin:0;color:var(--color-text-secondary,#717680);font:12px/1.5 "Microsoft YaHei UI",sans-serif}
    #kq-panel h3{padding:2px 8px 4px;font-weight:600}
    #kq-panel footer{padding:6px 18px 14px}
    #kq-panel i{flex:none;width:30px;height:17px;border-radius:12px;background:rgba(128,137,153,.46)}
    #kq-panel i::after{content:"";display:block;background:#fff;width:13px;height:13px;
      margin:2px;border-radius:50%;box-shadow:0 1px 2px #0002}
    #kq-panel [aria-checked=true] i{background:var(--color-brand-primary,#7acc35)}
    #kq-panel [aria-checked=true] i::after{transform:translateX(13px)}
    @media (prefers-reduced-motion:no-preference){#kq-panel i::after{transition:transform .14s}}
  `;

  return function QuietPanel() {
    const trigger = React.useRef(null);
    const panel = React.useRef(null);
    const [flags, setFlags] = React.useState(() => Object.fromEntries(rows.map(([key]) => [key, enabled(key)])));
    const [note, setNote] = React.useState('');
    React.useEffect(() => {
      const node = panel.current;
      function sync() {
        trigger.current?.setAttribute('aria-expanded', String(node.matches(':popover-open')));
      }
      node.addEventListener('toggle', sync);
      return () => node.removeEventListener('toggle', sync);
    }, []);

    /** @param {string} key */
    function toggle(key) {
      const next = !flags[key];
      try { localStorage.setItem('kook-quiet.' + key, next ? 'on' : 'off'); }
      catch { setNote('无法保存设置，请检查本机存储。'); return; }
      setFlags({ ...flags, [key]: next });
      if (key === 'accelerator') setNote('加速器工具栏在下次加载时更新。');
    }
    function open() {
      const node = panel.current;
      const rect = trigger.current.getBoundingClientRect();
      node.style.right = Math.max(12, Math.min(innerWidth - 336, innerWidth - rect.right)) + 'px';
      node.style.top = (rect.bottom + 8) + 'px';
      node.togglePopover();
    }

    const hidden = rows.filter(([key,, selector]) => flags[key] && selector)
      .map(row => row[2] + '{display:none!important}').join('\n');
    return h(React.Fragment, null,
      h('style', null, styles + hidden),
      h('div', { id:'kq-panel', ref:panel, popover:'auto', role:'dialog', 'aria-label':'净化设置',
        onClick:e => e.stopPropagation(), onDoubleClick:e => e.stopPropagation() },
        h('header', null, '净化设置', h('button', { type:'button', 'aria-label':'关闭净化设置',
          onClick:() => { panel.current.hidePopover(); trigger.current.focus(); } }, '×')),
        ...groups.map(([heading, items]) => h('section', { key:heading }, h('h3', null, heading),
          ...items.map(([key, label]) => h('button', { type:'button', key, role:'switch',
            'aria-checked':flags[key], onClick:() => toggle(key) }, label, h('i', {'aria-hidden':true}))))),
        h('footer', { 'aria-live':'polite' }, note || '开启即屏蔽，设置自动保存在本机。')),
      h('button', { id:'kq-trigger', ref:trigger, type:'button', className:'win-title-bar-icon',
        title:'净化设置', 'aria-label':'净化设置', 'aria-controls':'kq-panel', 'aria-haspopup':'dialog',
        'aria-expanded':false, onClick:open },
        h('svg', { width:18, height:18, viewBox:'0 0 24 24', fill:'none', stroke:'currentColor',
          strokeWidth:1.8, strokeLinecap:'round', 'aria-hidden':true },
          h('path',{d:'M3 7h4m5 0h9M3 17h9m5 0h4'}),
          h('circle',{cx:9.5,cy:7,r:2.5}), h('circle',{cx:14.5,cy:17,r:2.5}))));
  };
}

module.exports = { createPanel, enabled, filterTools };
