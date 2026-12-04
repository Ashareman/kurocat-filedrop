// 复制东西 → 猫头顶冒💡 → 一键收进知识库 / 存成待办

import { invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';

let bubble: HTMLDivElement | null = null;
let hideTimer: number | undefined;
let pausedUntil = 0;
let current = '';

const CSS = `
#fd-clip{position:fixed;left:50%;bottom:8px;transform:translateX(-50%);width:min(376px,calc(100vw - 14px));
  background:rgba(23,25,32,.97);border:1px solid rgba(255,255,255,.11);border-radius:13px;
  padding:12px 14px 12px;display:none;z-index:100000;box-shadow:0 18px 44px rgba(0,0,0,.6);
  font-family:-apple-system,"PingFang SC",sans-serif}
#fd-clip .top{display:flex;align-items:center;gap:8px}
#fd-clip .bulb{font-size:18px;line-height:1}
#fd-clip .h{font-size:12.5px;color:rgba(255,255,255,.93);font-weight:600;flex:1}
#fd-clip .x{cursor:pointer;color:rgba(255,255,255,.4);font-size:13px;padding:0 2px}
#fd-clip .pv{font-size:11px;color:rgba(255,255,255,.55);margin:7px 0 0;
  white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
#fd-clip .dup{font-size:10.5px;color:#ffb454;margin-top:4px;display:none}
#fd-clip .acts{display:flex;gap:8px;margin-top:10px;align-items:center}
#fd-clip button{border:none;border-radius:7px;padding:6px 12px;font-size:11.5px;color:#fff;
  cursor:pointer;font-family:inherit}
#fd-clip .save{background:#336bf2}
#fd-clip .todo{background:#298c6b}
#fd-clip .hint{margin-left:auto;font-size:9.5px;color:rgba(255,255,255,.28)}
`;

function ensure() {
  if (bubble) return;
  const st = document.createElement('style');
  st.textContent = CSS;
  document.head.appendChild(st);

  bubble = document.createElement('div');
  bubble.id = 'fd-clip';
  bubble.innerHTML = `
    <div class="top"><span class="bulb">💡</span><span class="h">这段要收起来吗？</span><span class="x">✕</span></div>
    <div class="pv"></div>
    <div class="dup"></div>
    <div class="acts">
      <button class="save">收进知识库</button>
      <button class="todo">存成待办</button>
      <span class="hint">8 秒后收起</span>
    </div>`;
  document.body.appendChild(bubble);

  bubble.querySelector('.x')!.addEventListener('click', () => hide(true));
  bubble.querySelector('.save')!.addEventListener('click', () => act(false));
  bubble.querySelector('.todo')!.addEventListener('click', () => act(true));
}

function hide(userActed: boolean) {
  window.clearTimeout(hideTimer);
  if (bubble) bubble.style.display = 'none';
  if (userActed) pausedUntil = Date.now() + 45_000;
}

async function act(asTodo: boolean) {
  const text = current;
  hide(true);
  try {
    const path = await invoke<string>('fd_clip_save', { text, asTodo });
    const rel = path.split(/[\\/]/).slice(-2).join('/');
    toast(asTodo ? `已存成待办 · ${rel}` : `已收进知识库 · ${rel}`);
    void invoke('fd_log', { msg: `[clip] ${asTodo ? '待办' : '知识库'} ← ${text.slice(0, 24)}` });
  } catch (e) {
    toast(`保存失败：${String(e)}`);
    void invoke('fd_log', { msg: `[clip] 保存失败 ${String(e)}` });
  }
}

function toast(msg: string) {
  const t = document.createElement('div');
  t.textContent = msg;
  t.style.cssText = `position:fixed;left:50%;bottom:8px;transform:translateX(-50%);
    background:rgba(20,22,28,.96);color:#fff;font-size:11.5px;padding:8px 14px;border-radius:9px;
    border:1px solid rgba(255,255,255,.12);z-index:100001;font-family:-apple-system,"PingFang SC",sans-serif;`;
  document.body.appendChild(t);
  window.setTimeout(() => t.remove(), 3200);
}

async function show(text: string) {
  ensure();
  if (!bubble) return;
  current = text;

  const pv = bubble.querySelector('.pv') as HTMLDivElement;
  const one = text.replace(/\s+/g, ' ').trim();
  pv.textContent = one.length > 46 ? `${one.slice(0, 45)}…` : one;

  const h = bubble.querySelector('.h') as HTMLSpanElement;
  const dup = bubble.querySelector('.dup') as HTMLDivElement;
  h.textContent = '这段要收起来吗？';
  dup.style.display = 'none';

  try {
    const seen = await invoke<string | null>('fd_clip_seen', { text });
    if (seen) {
      const [action, when] = seen.split('|');
      h.textContent = '这段刚才收过了';
      dup.textContent = `⚠️ ${when}已经收进${action}了`;
      dup.style.display = 'block';
      void invoke('fd_log', { msg: `[clip] 重复内容：${when}收进过${action}` });
    }
  } catch {
    /* 判重失败不影响展示 */
  }

  bubble.style.display = 'block';
  void invoke('fd_log', { msg: `[clip] 弹提示 ${one.slice(0, 20)}` });
  window.clearTimeout(hideTimer);
  hideTimer = window.setTimeout(() => hide(false), 8000);
}

export function initClipBubble() {
  ensure();
  void listen<string>('filedrop:clip', (ev) => {
    if (Date.now() < pausedUntil) return;
    if (bubble && bubble.style.display === 'block') return;
    void show(ev.payload);
  });
}
