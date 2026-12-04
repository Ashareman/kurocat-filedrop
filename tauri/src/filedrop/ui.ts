// 拖文件到猫身上 → 选两级 → 落位。UI 全部用 DOM 画，不碰现有 canvas。

import { getCurrentWebview } from '@tauri-apps/api/webview';
import { invoke } from '@tauri-apps/api/core';
import { CATEGORIES, DOC_TYPES, applyConfig, docType, matchClient, plan, type Plan } from './tables';
import { initClipBubble } from './clip';
import { initTodoCard } from './todo';

interface AiVerdict { category: string; target: string; confidence: string; reason: string }

/** 每个类别各自允许的二级名称，避免跨类别串味（key 用配置里的真实类名） */
function aiAllowed(): Record<string, string[]> {
  const [cust, company, priv, study, urgent] = [
    CATEGORIES[0]?.name ?? '客户资料',
    CATEGORIES[1]?.name ?? '公司资料',
    CATEGORIES[2]?.name ?? '个人隐私资料',
    CATEGORIES[3]?.name ?? '学习资料',
    CATEGORIES[4]?.name ?? '紧急资料',
  ];
  return {
    [cust]: [],
    [company]: ['周报与汇报', '制度与流程', '会议纪要', '原厂资料', '绩效与考核', ...DOC_TYPES],
    [priv]: ['证件', '财务', '合同', '健康', '照片', '其他'],
    [study]: ['课程', '书籍', '笔记', '其他'],
    [urgent]: ['待处理'],
  };
}

interface CategoryInfo { name: string; path: string; exists: boolean }

/** 通知主程序：拖拽状态变了，让猫做反应 */
function tellCat(type: 'enter' | 'leave' | 'drop') {
  window.dispatchEvent(new CustomEvent('kurocat:filedrop', { detail: { type } }));
}

function toast(msg: string) {
  const t = document.createElement('div');
  t.textContent = msg;
  t.style.cssText = `position:fixed;left:50%;bottom:8px;transform:translateX(-50%);
    background:rgba(20,22,28,.97);color:#fff;font-size:11.5px;padding:8px 14px;border-radius:9px;
    border:1px solid rgba(255,255,255,.12);z-index:100001;font-family:-apple-system,"PingFang SC",sans-serif;`;
  document.body.appendChild(t);
  window.setTimeout(() => t.remove(), 3600);
}

function note(msg: string) {
  void invoke('fd_log', { msg: `[ui] ${msg}` }).catch(() => {});
}

let layout: CategoryInfo[] = [];
let clients: string[] = [];
let panel: HTMLDivElement | null = null;
let trace: HTMLDivElement | null = null;
let stage: 'none' | 'category' | 'detail' = 'none';
let currentCat: string | null = null;
let pendingFiles: string[] = [];
let currentPlan: Plan | null = null;
let lastContent = '';
let hideTimer: number | undefined;
let traceTimer: number | undefined;

/** 泡泡离窗口顶部的距离，觉得高低不合适就改这一个数 */
const BUBBLE_TOP = 8;

const CSS = `
#fd-panel{position:fixed;left:50%;bottom:10px;transform:translateX(-50%);width:min(392px,calc(100vw - 14px));
  background:rgba(23,25,31,.97);border:1px solid rgba(255,255,255,.10);border-radius:13px;
  padding:10px;display:none;z-index:99999;font-family:-apple-system,"PingFang SC",sans-serif;
  box-shadow:0 18px 44px rgba(0,0,0,.55)}
#fd-panel .h{font-size:11px;color:rgba(255,255,255,.5);margin:0 2px 8px}
#fd-panel .row{display:grid;grid-template-columns:repeat(5,1fr);gap:6px}
#fd-panel .cell{background:rgba(255,255,255,.07);border-radius:9px;padding:9px 2px;text-align:center;
  cursor:pointer;transition:background .12s}
#fd-panel .cell:hover{background:rgba(77,141,255,.28)}
#fd-panel .cell b{display:block;font-size:15px;color:#fff;font-weight:600;line-height:1.25}
#fd-panel .cell span{font-size:8.5px;color:rgba(255,255,255,.52);display:block;
  white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
#fd-panel .foot{font-size:9.5px;color:rgba(255,255,255,.3);margin-top:8px;text-align:right}
#fd-trace{position:fixed;top:${BUBBLE_TOP}px;left:50%;transform:translateX(-50%);width:min(306px,calc(100vw - 14px));
  background:rgba(16,19,26,.93);border:1px solid rgba(255,255,255,.13);border-radius:16px;
  padding:10px 13px 11px;font-family:ui-monospace,Menlo,monospace;font-size:10px;line-height:1.62;
  color:#cfd6e2;display:none;z-index:99998;
  box-shadow:0 8px 20px rgba(0,0,0,.42);
  transform-origin:50% 100%;animation:fdPop .22s cubic-bezier(.2,.9,.3,1.1)}
#fd-trace::after{content:"";position:absolute;left:50%;bottom:-12px;width:10px;height:10px;
  border-radius:50%;transform:translateX(-50%);background:rgba(16,19,26,.95);
  border:1px solid rgba(255,255,255,.15)}
#fd-trace::before{content:"";position:absolute;left:50%;bottom:-21px;width:6px;height:6px;
  border-radius:50%;transform:translateX(-50%);background:rgba(16,19,26,.95);
  border:1px solid rgba(255,255,255,.13)}
#fd-trace .ln{opacity:0;transform:translateY(3px);
  animation:fdIn .2s cubic-bezier(.2,.8,.3,1) forwards;white-space:pre-wrap}
#fd-trace .ln.arrow{color:#35c9c0}
#fd-trace .ln.ok{color:#3ddc84}
#fd-trace .ln.hit{color:#ffb454}
#fd-trace .ln.dim{color:rgba(255,255,255,.42)}
@keyframes fdPop{from{opacity:0;transform:translateX(-50%) scale(.82) translateY(10px)}
  to{opacity:1;transform:translateX(-50%) scale(1) translateY(0)}}
@keyframes fdIn{to{opacity:1;transform:translateY(0)}}
`;

function ensureStyle() {
  if (document.getElementById('fd-style')) return;
  const st = document.createElement('style');
  st.id = 'fd-style';
  st.textContent = CSS;
  document.head.appendChild(st);
}

function ensurePanel() {
  ensureStyle();
  if (panel) return;
  panel = document.createElement('div');
  panel.id = 'fd-panel';
  document.body.appendChild(panel);
  trace = document.createElement('div');
  trace.id = 'fd-trace';
  document.body.appendChild(trace);
}

let lineQueue: string[] = [];
let draining = false;

const sleep = (ms: number) => new Promise((r) => window.setTimeout(r, ms));

function lineClass(text: string): string {
  if (text.startsWith('✓')) return 'ok';
  if (text.startsWith('→')) return 'arrow';
  if (text.startsWith('⚠') || text.includes('改判')) return 'hit';
  if (text.startsWith('▸ AI 跳过') || text.startsWith('▸ 读不到')) return 'dim';
  return '';
}

function pushLine(text: string) {
  if (!trace) return;
  const box = trace.querySelector('.box') as HTMLDivElement | null;
  if (!box) return;
  const d = document.createElement('div');
  d.className = `ln ${lineClass(text)}`.trim();
  d.textContent = text;
  box.appendChild(d);
  while (box.children.length > 5) box.removeChild(box.firstChild!);
}

async function drain() {
  if (draining) return;
  draining = true;
  while (lineQueue.length) {
    pushLine(lineQueue.shift()!);
    await sleep(190);
  }
  draining = false;
}

/** 一行一行往外吐，不要一次糊上去 */
function say(line: string) {
  if (!trace) return;
  trace.style.display = 'block';
  lineQueue.push(line);
  void drain();
}

function resetTrace(first: string) {
  ensurePanel();
  if (!trace) return;
  trace.style.display = 'block';
  trace.innerHTML = '<div class="box"></div>';
  lineQueue = [];
  draining = false;
  for (const l of first.split('\n')) lineQueue.push(l);
  void drain();
  const r = trace.getBoundingClientRect();
  note(`trace 位置 ${Math.round(r.x)},${Math.round(r.y)} 尺寸 ${Math.round(r.width)}x${Math.round(r.height)} 窗口 ${window.innerWidth}x${window.innerHeight}`);
}

function renderCategories() {
  if (!panel) return;
  const cats = layout.length ? layout : CATEGORIES.map((c) => ({ name: c.name, path: '', exists: false }));
  panel.innerHTML = `<div class="h">这一步：放哪一类</div>
    <div class="row">${cats
      .slice(0, 5)
      .map(
        (c, i) =>
          `<div class="cell" data-i="${i}"><b>${c.name.slice(0, 2)}</b><span>${c.name.replace(/^.{2}/, '')}</span></div>`,
      )
      .join('')}</div>
    <div class="foot">拖到格子上松手 = 按这一类的建议落位 · 直接拖到猫身上 = 一步到位</div>`;
  panel.style.display = 'block';
  stage = 'category';
  currentCat = null;
  bindCells();
}

function renderDetail(cat: string) {
  if (!panel) return;
  const subs = cat === '客户资料'
    ? (clients.length ? clients : ['（没有客户目录）']).slice(0, 5)
    : [docType(currentFilesName(), ''), '通用文档', '认证资料', '硬件资料', '问题与日志'];
  const uniq = Array.from(new Set(subs)).slice(0, 5);
  panel.innerHTML = `<div class="h">${cat} · 再选一层</div>
    <div class="row">${uniq
      .map((s, i) => `<div class="cell" data-i="${i}"><b>${s.slice(0, 4)}</b><span>${s.replace(/^.{4}/, '').slice(0, 6)}</span></div>`)
      .join('')}</div>
    <div class="foot">点一下落位 · 点空白处取消</div>`;
  panel.style.display = 'block';
  stage = 'detail';
  currentCat = cat;
  panel.querySelectorAll<HTMLElement>('.cell').forEach((el) => {
    el.onclick = () => {
      const i = Number(el.dataset.i);
      const sub = uniq[i];
      const segs = cat === '客户资料' ? [sub, docType(currentFilesName(), '')] : [sub];
      commit(cat, segs, `${cat}/${segs.join(' / ')}`, '手动');
    };
  });
}

/** 兼容 macOS/Linux 的 / 和 Windows 的 \\ */
function baseName(p: string): string {
  const parts = p.split(/[\\/]/);
  return parts[parts.length - 1] || p;
}

/** 规则拿不准时问模型，结论回填到 currentPlan */
async function aiReview(name: string, content: string) {
  try {
    const v = await invoke<AiVerdict>('fd_ai_classify', {
      name,
      content,
      clients,
      allowed: aiAllowed(),
      hint: currentPlan ? `${currentPlan.category}/${currentPlan.sub}` : '',
    });
    if (!v.target) {
      note(`AI 结论不可用（${v.category}/${v.target || '空'}），按规则走`);
      say('▸ AI 没给出可用目标，仍按规则');
      return;
    }
    const sub = v.category === '客户资料' ? `${v.target}/${docType(name, '')}` : v.target;
    currentPlan = {
      category: v.category,
      sub,
      reason: `AI 复核 ${v.confidence}：${v.reason}`,
    };
    note(`AI ${v.category}/${v.target} [${v.confidence}] ${v.reason}`);
    say(`▸ AI 复核：${v.category}/${v.target}（${v.confidence}）${v.reason}`);
    say(`→ 改按 AI 的方案：${v.category}/${sub}`);
    if (trace && trace.style.display === 'none') {
      toast(`AI 认为应归：${v.category}/${sub}`);
    }
  } catch (e) {
    note(`AI 复核失败：${String(e)}`);
    say('▸ AI 复核不可用，按规则走');
  }
}

function currentFilesName(): string {
  return baseName(pendingFiles[0] ?? '');
}

async function commit(category: string, segments: string[], label: string, source = '规则') {
  if (!pendingFiles.length) return;
  const prefix = segments[segments.length - 1] ?? '';
  let ok = 0;
  const errs: string[] = [];
  for (const src of pendingFiles) {
    try {
      const dest = await invoke<string>('fd_move', { src, category, segments, prefix });
      ok++;
      void invoke('fd_archive_append', {
        file: baseName(dest),
        from: baseName(src),
        to: label,
        path: dest,
        source,
        conf: '',
      }).catch((e) => note(`流水写入失败：${String(e)}`));
    } catch (e) {
      errs.push(`${baseName(src)}: ${String(e)}`);
    }
  }
  note(`commit ${category}/${segments.join('/')} → ok=${ok} err=${errs.join(';') || '-'}`);
  say(errs.length ? `✗ ${errs[0]}` : `✓ 已移动 ${ok} 个 → ${label}`);
  pendingFiles = [];
  hideSoon(4200);
}

/** 面板先收，判断链多留一会儿，让人能看清它刚才怎么想的 */
function hideSoon(ms = 0) {
  window.clearTimeout(hideTimer);
  hideTimer = window.setTimeout(() => {
    if (panel) panel.style.display = 'none';
    stage = 'none';
    currentCat = null;
    pendingFiles = [];
  }, ms || 4000);
  window.clearTimeout(traceTimer);
  traceTimer = window.setTimeout(() => {
    if (trace) trace.style.display = 'none';
  }, (ms || 4000) + 5000);
}

function bindCells() {
  if (!panel) return;
  panel.querySelectorAll<HTMLElement>('.cell').forEach((el) => {
    el.onclick = () => {
      const i = Number(el.dataset.i);
      const name = (layout[i]?.name) ?? CATEGORIES[i]?.name;
      if (name) renderDetail(name);
    };
  });
}

export function initFileDrop() {
  ensurePanel();
  initClipBubble();
  initTodoCard();
  void (async () => {
    try {
      const cfg = await invoke<{ categories: CategoryInfo[]; alias: Record<string, string> }>('fd_config');
      applyConfig(
        cfg.categories.map((c) => ({ name: c.name, dir: c.path })),
        cfg.alias ?? {},
      );
    } catch (e) {
      void invoke('fd_log', { msg: `配置读取失败：${String(e)}` }).catch(() => {});
    }
    try {
      const cats = await invoke<CategoryInfo[]>('fd_layout');
      const cls = await invoke<string[]>('fd_clients');
      await invoke('fd_log', {
        msg: `filedrop ready | 类别 ${cats.map((c) => c.name).join('/')} | 客户 ${cls.length} 个`,
      });
    } catch (e) {
      void invoke('fd_log', { msg: `filedrop init failed: ${String(e)}` }).catch(() => {});
    }
  })();

  getCurrentWebview()
    .onDragDropEvent(async (ev) => {
      const p = ev.payload;
      if (p.type === 'enter') {
        pendingFiles = p.paths.filter((x) => !x.toLowerCase().endsWith('.kurocat'));
        if (!pendingFiles.length) return;
        tellCat('enter');
        note(`enter ${pendingFiles.length} 个：${pendingFiles.map(baseName).join(',')}`);
        try {
          await invoke('fd_set_drag', { dragging: true });
        } catch (e) {
          note(`fd_set_drag 失败：${String(e)}`);
        }
        try {
          layout = await invoke<CategoryInfo[]>('fd_layout');
        } catch (e) {
          note(`fd_layout 失败：${String(e)}`);
          layout = CATEGORIES.map((c) => ({ name: c.name, path: '', exists: false }));
        }
        try {
          clients = await invoke<string[]>('fd_clients');
        } catch (e) {
          note(`fd_clients 失败：${String(e)}`);
          clients = [];
        }
        const name = currentFilesName();
        const { client } = matchClient(name, clients);
        currentPlan = plan(name, undefined, client);
        resetTrace(
          `▸ 收到 ${name}\n▸ ${currentPlan.reason}\n→ 规则方案：${currentPlan.category}/${currentPlan.sub}`,
        );
        renderCategories();
        // 抽正文，抽完再用它复核一遍
        void (async () => {
          try {
            const text = await invoke<string>('fd_extract', { path: pendingFiles[0] });
            lastContent = text;
            if (text) {
              say(`▸ 扫了正文 ${text.length} 字`);
              const better = plan(name, text, client);
              if (better.sub !== currentPlan!.sub || better.category !== currentPlan!.category) {
                currentPlan = better;
                say(`→ 结合正文改判：${better.category}/${better.sub}（${better.reason}）`);
              } else {
                say('→ 正文与文件名判断一致');
              }
            } else {
              say('▸ 读不到正文，只看文件名');
            }
          } catch (e) {
            note(`抽取失败：${String(e)}`);
          }
          if (!client) {
            void aiReview(name, lastContent);
          } else {
            note(`AI 跳过：已匹配客户「${client}」`);
            say(`▸ 已匹配客户「${client}」，不再问模型`);
          }
        })();
      } else if (p.type === 'drop') {
        tellCat('drop');
        note(`drop 到达，pending=${pendingFiles.length} stage=${stage} plan=${currentPlan?.category ?? '-'}/${currentPlan?.sub ?? '-'}`);
        try {
          await invoke('fd_set_drag', { dragging: false });
        } catch (e) {
          note(`fd_set_drag(false) 失败：${String(e)}`);
        }
        if (!pendingFiles.length) {
          note('drop 但没有 pending 文件，跳过');
          return;
        }
        // 直接落在猫身上：按规则方案一步到位
        if (stage === 'category' && currentPlan) {
          const segs = currentPlan.sub.split('/');
          say(`→ 直接落位：${currentPlan.category}/${currentPlan.sub}`);
          const src = currentPlan.reason.startsWith('AI') ? 'AI' : '规则';
          commit(currentPlan.category, segs, `${currentPlan.category}/${currentPlan.sub}`, src);
          return;
        }
        hideSoon(4200);
      } else if (p.type === 'leave') {
        tellCat('leave');
        await invoke('fd_set_drag', { dragging: false });
        if (stage === 'category') hideSoon(600);
      }
    })
    .then(() => invoke('fd_log', { msg: 'drag listener attached' }))
    .catch((e) => {
      void invoke('fd_log', { msg: `drag listener failed: ${String(e)}` }).catch(() => {});
    });
}
