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
 * @typedef {[key: string, label: string, selector: string, detail?: string]} PanelOption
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
    ['广告与弹窗', [
      ['splash', '跳过开屏广告', ''],
      ['banners', '隐藏频道横幅和房间轮播', ''],
      ['roomAds', '拦截进出房间弹窗', ''],
      ['serverPromo', '隐藏服务器活动推广', ''],
      ['shopPopup', '拦截商城自动弹窗', ''],
      ['otherAds', '屏蔽其他页面广告', '', '播放中心、表情、发现和点赞列表']
    ]],
    ['发现与商城', [
      ['discoverStart', '启动时跳过发现页', '', '直接进入在线好友页，仍可手动打开发现'],
      ['discoverTips', '隐藏发现页推广提醒', ''],
      ['shopBadge', '隐藏商城红点和动画', ''],
      ['shopBubble', '隐藏商城推广气泡', ''],
      ['menuTips', '隐藏个人菜单推广', '', '商城、会员和服务器助力提示']
    ]],
    ['组队与小游戏', [
      ['teamTools', '隐藏标题栏组队工具', ''],
      ['recruit', '隐藏成员列表招募卡片', '.team-summary'],
      ['invite', '隐藏组队邀请倒计时', '.team-channel-hint'],
      ['games', '隐藏麦位小游戏推荐', [
        '.voice-mini-game-card:is(.is-guide,.is-preview)',
        '.flex-host-item:has(> .voice-mini-game-card:is(.is-guide,.is-preview))',
        '.stage-row:has(> .flex-host-item > .voice-mini-game-card:is(.is-guide,.is-preview)):not(:has(> .flex-host-item > :not(.voice-mini-game-card.is-guide,.voice-mini-game-card.is-preview)))'
      ].join(',')],
      ['gameButtons', '隐藏小游戏入口', '.mini-game-entry', '聊天栏和语音栏']
    ]],
    ['语音与推广', [
      ['voiceOffers', '隐藏语音面板推广任务', '', '仅隐藏未领取的任务，不影响进度和领奖'],
      ['upsell', '隐藏升级提示',
        '.ssd-upgrade-entry,.buff-hq-tooltip__cta,.golive-self-upgrade-icon,[data-for="audience-box-tooltip"]:has(> .golive-self-upgrade-icon)', '屏幕分享、直播和语音'],
      ['accelerator', '隐藏加速器推广和入口', [
        '.user-setting-menu-list .menu-inner-button',
        '.user-setting-mf-panel:has(> .user-setting-mf-toolbox-form .app-tool-item .app-tool-logo > svg[viewBox="0 0 48 48"])',
        '.bar-kook-booster', '.tool-item:has(> img[src*="toolitem-xunyou-"])',
        '.panel-tool-item:has(img[src*="tool-panel-xunyou-"])'
      ].join(',')],
      ['recorder', '隐藏录音面板横幅', '.recording-ctrl-panel-banner']
    ]],
    ['声音与特效', [
      ['orders', '静音陪玩订单提醒', '', '不影响消息和进出频道提示音'],
      ['gifts', '隐藏送礼动画', '.gift-canvas,.gift-play-item,.radio-guild-gift-canvas', '保留礼物文字消息']
    ]]
  ];
  const rows = groups.flatMap(group => group[1]);
  const styles = `
    #kq-trigger{cursor:pointer;padding:0;border:0;background:transparent;-webkit-app-region:no-drag}
    #kq-trigger:hover,#kq-trigger[aria-expanded=true]{color:var(--color-brand-active,#65ad23);background:rgba(120,180,65,.12)}
    #kq-panel{position:fixed;inset:44px 12px auto auto;margin:0;width:min(356px,calc(100vw - 24px));
      max-height:calc(100vh - 70px);overflow:auto;overscroll-behavior:contain;box-sizing:border-box;
      --kq-muted:var(--color-text-secondary,#717680);--kq-line:rgba(128,135,150,.19);
      --kq-bg:var(--color-bg-elevated,#fff);--kq-accent:var(--color-brand-primary,#72bd30);
      color:var(--color-text-primary,#2e303a);background:var(--kq-bg);
      border:1px solid var(--kq-line);border-radius:14px;box-shadow:0 12px 42px #0d17232b,0 2px 8px #0d172312;
      font:13px/1.5 "Microsoft YaHei UI",sans-serif;text-align:left;white-space:normal;-webkit-app-region:no-drag}
    #kq-panel:not(:popover-open){display:none}
    #kq-panel:popover-open{display:block;padding:0}
    #kq-panel header,#kq-panel button,#kq-panel .kq-group{display:flex;align-items:center;gap:8px}
    #kq-panel header{padding:14px 14px 11px 18px;position:sticky;top:0;z-index:1;background:var(--kq-bg)}
    #kq-panel strong{font:600 16px/1.5 "Microsoft YaHei UI",sans-serif}
    #kq-panel button{cursor:pointer;font:inherit;color:inherit;border:0;background:none;
      padding:8px;border-radius:7px;text-align:left;-webkit-app-region:no-drag}
    #kq-panel button:hover{background:rgba(127,135,145,.11)}
    #kq-panel button:focus-visible,#kq-trigger:focus-visible{outline:2px solid var(--kq-accent)}
    #kq-panel header button{margin-left:auto;width:26px;height:26px;justify-content:center;padding:0;color:var(--kq-muted);font-size:19px}
    #kq-panel section{padding:5px 10px;border-top:1px solid var(--kq-line)}
    #kq-panel .kq-heading{flex:1;font-weight:600;gap:9px}
    #kq-panel .kq-heading::before{content:"";width:6px;height:6px;border:solid currentColor;border-width:0 1.5px 1.5px 0;
      transform:rotate(-45deg);margin:0 3px 0 1px;color:var(--kq-muted)}
    #kq-panel .kq-heading[aria-expanded=true]::before{transform:translateY(-2px) rotate(45deg)}
    #kq-panel small,#kq-panel footer,#kq-panel .kq-batch{color:var(--kq-muted);font:12px/1.5 "Microsoft YaHei UI",sans-serif}
    #kq-panel .kq-batch{padding:4px 9px;border:1px solid var(--kq-line);border-radius:8px}
    #kq-panel .kq-body{padding:0 0 4px}
    #kq-panel .kq-body[hidden]{display:none}
    #kq-panel [role=switch]{width:100%;justify-content:space-between;padding:8px 10px 8px 26px}
    #kq-panel [role=switch] small{display:block;margin-top:2px;white-space:normal}
    #kq-panel footer{padding:11px 18px;border-top:1px solid var(--kq-line);background:var(--kq-bg)}
    #kq-panel i{flex:none;width:30px;height:17px;border-radius:12px;background:rgba(128,137,153,.46)}
    #kq-panel i::after{content:"";display:block;background:#fff;width:13px;height:13px;
      margin:2px;border-radius:50%;box-shadow:0 1px 2px #0002}
    #kq-panel [aria-checked=true] i{background:var(--kq-accent)}
    #kq-panel [aria-checked=true] i::after{transform:translateX(13px)}
    @media (prefers-reduced-motion:no-preference){#kq-panel i::after{transition:transform .14s}}
  `;

  return function QuietPanel() {
    const trigger = React.useRef(null);
    const panel = React.useRef(null);
    const [flags, setFlags] = React.useState(() => Object.fromEntries(rows.map(([key]) => [key, enabled(key)])));
    const [note, setNote] = React.useState('');
    const [expanded, setExpanded] = React.useState(0);
    React.useEffect(() => {
      const node = panel.current;
      function sync() {
        trigger.current?.setAttribute('aria-expanded', String(node.matches(':popover-open')));
      }
      node.addEventListener('toggle', sync);
      return () => node.removeEventListener('toggle', sync);
    }, []);

    /** @param {PanelOption[]} items @param {boolean} next */
    function change(items, next) {
      const updated = { ...flags };
      const keys = items.map(([key]) => key).filter(key => flags[key] !== next);
      try {
        for (const key of keys) {
          localStorage.setItem('kook-quiet.' + key, next ? 'on' : 'off');
          updated[key] = next;
        }
        if (keys.includes('discoverStart')) setNote('已保存，下次启动 KOOK 时生效。');
        else if (keys.some(key => ['teamTools','shopBadge','shopBubble','menuTips','discoverTips','banners','accelerator'].includes(key)))
          setNote('已保存，部分入口和提醒重启 KOOK 后更新。');
        else if (keys.some(key => ['splash','roomAds','serverPromo','shopPopup','otherAds','voiceOffers'].includes(key)))
          setNote('已保存，下次加载时生效。');
        else setNote('已保存并生效。');
      } catch { setNote('部分设置未保存，请检查本机存储。'); }
      setFlags(updated);
    }
    function open() {
      const node = panel.current;
      const rect = trigger.current.getBoundingClientRect();
      node.style.right = Math.max(12, Math.min(innerWidth - 368, innerWidth - rect.right)) + 'px';
      node.style.top = (rect.bottom + 8) + 'px';
      node.style.maxHeight = Math.max(100, innerHeight - rect.bottom - 20) + 'px';
      node.togglePopover();
    }

    const hidden = rows.filter(([key,, selector]) => flags[key] && selector)
      .map(row => row[2] + '{display:none!important}').join('\n');
    return h(React.Fragment, null,
      h('style', null, styles + hidden),
      h('div', { id:'kq-panel', ref:panel, popover:'auto', role:'dialog', 'aria-label':'净化设置',
        onClick:e => e.stopPropagation(), onDoubleClick:e => e.stopPropagation() },
        h('header', null, h('strong',null,'净化设置'),
          h('small',null,'已启用 ' + rows.filter(([key]) => flags[key]).length + ' 项屏蔽规则'),
          h('button', { type:'button', 'aria-label':'关闭净化设置',
            onClick:() => { panel.current.hidePopover(); trigger.current.focus(); } }, '×')),
        ...groups.map(([heading, items], index) => {
          const count = items.filter(([key]) => flags[key]).length;
          const all = count === items.length;
          const id = 'kq-group-' + index;
          const batch = all ? '取消屏蔽' : '全部屏蔽';
          return h('section', { key:heading },
            h('div', {className:'kq-group'},
              h('button', { type:'button',className:'kq-heading','aria-controls':id,
                'aria-expanded':expanded === index, onClick:() => setExpanded(expanded === index ? -1 : index) },
                heading, h('small',null,'已屏蔽 ' + count + ' / ' + items.length)),
              h('button', { type:'button',className:'kq-batch','aria-label':batch + '（' + heading + '）',
                onClick:() => change(items, !all) }, batch)),
            h('div',{id,className:'kq-body',hidden:expanded !== index},
              ...items.map(item => {
                const [key, label,, detail] = item;
                return h('button', { type:'button', key, role:'switch', 'data-key':key,
                  'aria-checked':flags[key], onClick:() => change([item], !flags[key]) },
                  h('span', null, label, detail && h('small',null,detail)), h('i', {'aria-hidden':true}));
              })));
        }),
        h('footer', { 'aria-live':'polite' }, note || '打开开关即可屏蔽，关闭后恢复 KOOK 默认行为。')),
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
