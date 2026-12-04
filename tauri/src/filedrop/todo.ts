// 空闲待办卡片：停手 3 分钟，猫旁边递几条

import { invoke } from '@tauri-apps/api/core';

interface TodoItem {
  text: string;
  source: string;
  note: string;
  file: string;
  line: number;
}

/** 停手多久算空闲（秒） */
const IDLE_SECONDS = 180;
/** 同一条卡片两次之间至少隔多久（毫秒） */
const COOLDOWN = 10 * 60 * 1000;

let card: HTMLDivElement | null = null;
let lastShown = 0;
let items: TodoItem[] = [];

const CSS = `
#fd-todo{position:fixed;left:50%;bottom:8px;transform:translateX(-50%);width:min(376px,calc(100vw - 14px));
  background:rgba(22,25,31,.97);border:1px solid rgba(255,255,255,.10);border-radius:13px;
  padding:13px 14px 9px;display:none;z-index:99999;box-shadow:0 16px 38px rgba(0,0,0,.5);
  font-family:-apple-system,"PingFang SC",sans-serif;animation:fdPop2 .24s cubic-bezier(.2,.9,.3,1.1)}
@keyframes fdPop2{from{opacity:0;transform:translateX(-50%) translateY(8px) scale(.96)}
  to{opacity:1;transform:translateX(-50%) translateY(0) scale(1)}}
#fd-todo .th{font-size:12px;color:rgba(255,255,255,.9);font-weight:600;margin-bottom:9px}
#fd-todo .r{display:flex;align-items:center;gap:9px;padding:6px 5px;border-radius:8px}
#fd-todo .r:hover{background:rgba(255,255,255,.05)}
#fd-todo .bx{width:13px;height:13px;border-radius:3px;border:1.2px solid rgba(255,255,255,.3);
  flex:none;cursor:pointer;transition:all .15s}
#fd-todo .bx:hover{background:#3ddc84;border-color:#3ddc84}
#fd-todo .m{flex:1;min-width:0}
#fd-todo .m b{display:block;font-size:12px;font-weight:400;color:rgba(255,255,255,.88);
  white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
#fd-todo .m span{font-size:9.5px;color:rgba(255,255,255,.36)}
#fd-todo .tg{font-size:8.5px;padding:2px 7px;border-radius:4px;color:#fff;flex:none}
#fd-todo .tg.clip{background:rgba(150,104,26,.94)}
#fd-todo .tg.life{background:rgba(110,84,40,.94)}
#fd-todo .tg.note{background:rgba(255,255,255,.16)}
#fd-todo .ft{font-size:9.5px;color:rgba(255,255,255,.3);margin-top:7px;text-align:right}
`;

function ensure() {
  if (card) return;
  const st = document.createElement('style');
  st.textContent = CSS;
  document.head.appendChild(st);
  card = document.createElement('div');
  card.id = 'fd-todo';
  document.body.appendChild(card);
}

function badgeClass(src: string): string {
  if (src === '剪藏') return 'clip';
  if (src === '生活') return 'life';
  return 'note';
}

function render() {
  if (!card) return;
  if (!items.length) {
    card.style.display = 'none';
    return;
  }
  card.innerHTML =
    `<div class="th">歇了 3 分钟，这几件还挂着</div>` +
    items
      .map(
        (t, i) => `<div class="r" data-i="${i}">
          <div class="bx" data-done="${i}"></div>
          <div class="m"><b>${escapeHtml(t.text)}</b><span>${escapeHtml(t.note)}</span></div>
          <span class="tg ${badgeClass(t.source)}">${escapeHtml(t.source)}</span>
        </div>`,
      )
      .join('') +
    `<div class="ft">点左边方框＝做完了 · 敲键盘收起</div>`;

  card.querySelectorAll<HTMLElement>('[data-done]').forEach((el) => {
    el.addEventListener('click', (ev) => {
      ev.stopPropagation();
      void complete(Number(el.dataset.done));
    });
  });
  card.style.display = 'block';
}

function escapeHtml(s: string): string {
  return s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]!));
}

async function complete(i: number) {
  const t = items[i];
  if (!t) return;
  try {
    await invoke('fd_todo_done', { file: t.file, line: t.line, text: t.text });
    void invoke('fd_log', { msg: `[todo] 完成：${t.text.slice(0, 20)}` });
  } catch (e) {
    void invoke('fd_log', { msg: `[todo] 勾选失败 ${String(e)}` });
  }
  items.splice(i, 1);
  if (!items.length) {
    hide();
  } else {
    render();
  }
}

function hide() {
  if (card) card.style.display = 'none';
}

async function tick() {
  if (card && card.style.display === 'block') return;
  if (Date.now() - lastShown < COOLDOWN) return;
  let idle = 0;
  try {
    idle = await invoke<number>('fd_idle_seconds');
  } catch {
    return;
  }
  if (idle < IDLE_SECONDS) return;
  try {
    const list = await invoke<TodoItem[]>('fd_todos', { n: 3 });
    if (!list.length) return;
    items = list;
    lastShown = Date.now();
    render();
    void invoke('fd_log', { msg: `[todo] 空闲 ${Math.round(idle)}s，给 ${list.length} 条` });
  } catch (e) {
    void invoke('fd_log', { msg: `[todo] 读取失败 ${String(e)}` });
  }
}

export function initTodoCard() {
  ensure();
  // 启动时先记一次候选数量，方便排查
  void invoke<TodoItem[]>('fd_todos', { n: 3 })
    .then((l) => invoke('fd_log', { msg: `[todo] 候选 ${l.length} 条` }))
    .catch(() => {});

  window.setInterval(() => void tick(), 15_000);
  // 敲键盘就收起（窗口有焦点时有效）
  window.addEventListener('keydown', () => hide());
}
