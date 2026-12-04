// 文件归位 · 规则表（从 KuroCat Swift 版移植）

/** 五大类：默认中性名，启动时会用 ~/.filedrop/categories.json 覆盖 */
export let CATEGORIES: { name: string; dir: string }[] = [
  { name: '客户资料', dir: '客户项目' },
  { name: '公司资料', dir: '公司资料' },
  { name: '个人隐私资料', dir: '个人隐私资料' },
  { name: '学习资料', dir: '学习资料' },
  { name: '紧急资料', dir: '紧急资料' },
];

/** 别名表：型号/代号 → 客户目录名。仓库里不带真实客户，由本地配置注入 */
export let ALIAS: Record<string, string> = {};

/** 公司类别的显示名（第二个类别），源码里不写死 */
export function companyName(): string {
  return CATEGORIES[1]?.name ?? '公司资料';
}

export function applyConfig(cats: { name: string; dir: string }[], alias: Record<string, string>): void {
  if (Array.isArray(cats) && cats.length) CATEGORIES = cats;
  if (alias && typeof alias === 'object') ALIAS = alias;
}

export const STOP = new Set(
  `pdf doc docx xlsx xls ppt pptx pptm zip rar tar gz 7z png jpg jpeg html md txt patch diff dtsi
   v1 v2 v3 v4 v5 v10 ver version rev draft final copy the and for with from inc ltd
   项目 指南 手册 说明 文档 文件 资料 测试 报告 记录 列表 更新 需求 版本 客户 硬件 设计
   使用 兼容 原理图 位号图 提交 问题 分析 发布 正式 海外 国内 微信 图片 截图 屏幕
   试结 测试结论 fibocom`.split(/\s+/).filter(Boolean),
);

export const DOC_TYPES = [
  '认证资料', '硬件资料', '问题与日志', '软件与代码',
  '商务', '汇报与会议', '培训与资料', '通用文档',
] as const;

const DOC_RULES: [string, string[]][] = [
  ['认证资料', ['认证', 'fcc', 'ce认证', 'cta', '入网', 'srrc', 'ccc', '证书', '认证报告', 'carrier']],
  ['硬件资料', ['原理图', 'pcb', 'smt', '硬件', '设计指南', '位号图', '射频', 'layout', 'bom',
    'datasheet', 'schematic', 'checklist', '结构', '天线', '散热']],
  ['问题与日志', ['问题', 'issue', 'log', '日志', '不良', 'fail', '异常', '分析', '排查', 'bug',
    '个案', '客诉', '返修', '失效']],
  ['软件与代码', ['.patch', '.diff', 'sdk', '源码', '编译', '固件', '版本', 'release note',
    'code', 'git', '烧录', '驱动']],
  ['商务', ['报价', 'sow', '合同', '商务', '订单', 'invoice', '付款', '价格', 'quotation']],
  ['汇报与会议', ['周报', '月报', '会议', '纪要', '汇报', '计划', '总结', '策划', '方案',
    '建议书', '复盘', '述职']],
  ['培训与资料', ['培训', '教程', '课程', '入门', '手册', '指南', '白皮书', '笔记']],
];

/** 短拉丁词要按词边界匹配，否则 po 会命中 porting */
function hit(hay: string, k: string): boolean {
  if (k.length > 3 || /[\u4e00-\u9fff]/.test(k)) return hay.includes(k);
  let i = 0;
  while ((i = hay.indexOf(k, i)) >= 0) {
    const before = i === 0 ? ' ' : hay[i - 1];
    const after = i + k.length >= hay.length ? ' ' : hay[i + k.length];
    if (!/[a-z0-9]/.test(before) && !/[a-z0-9]/.test(after)) return true;
    i += k.length;
  }
  return false;
}

/** 文件名 3 分、正文 1 分，取最高且 ≥2 分 */
export function docType(name: string, content?: string): string {
  const n = name.toLowerCase();
  const c = (content ?? '').slice(0, 1200).toLowerCase();
  let best = '通用文档';
  let bestScore = 0;
  for (const [label, keys] of DOC_RULES) {
    let s = 0;
    for (const k of keys) {
      if (hit(n, k)) s += 3;
      if (hit(c, k)) s += 1;
    }
    if (s > bestScore) { bestScore = s; best = label; }
  }
  return bestScore >= 2 ? best : '通用文档';
}

/** 中文双字 + 拉丁词，去停用词 */
export function tokens(s: string): Set<string> {
  const out = new Set<string>();
  const lower = s.toLowerCase();
  for (const m of lower.matchAll(/[a-z][a-z0-9]{1,}/g)) {
    if (m[0].length >= 2 && !STOP.has(m[0])) out.add(m[0]);
  }
  const cjk = lower.match(/[\u4e00-\u9fff]+/g) ?? [];
  for (const run of cjk) {
    for (let i = 0; i + 1 < run.length; i++) {
      const g = run.slice(i, i + 2);
      if (!STOP.has(g)) out.add(g);
    }
    if (run.length <= 4 && !STOP.has(run)) out.add(run);
  }
  return out;
}

const PRIVATE_KEYS = ['身份证', '户口', '护照', '银行', '社保', '公积金', '工资', '简历',
  'offer', '体检', '病历', '保险单', '密码', '私人'];
const URGENT_KEYS = ['紧急', '加急', 'urgent', 'asap', '马上'];
const COMPANY_KEYS = ['周报', '月报', '制度', '流程', '规范', 'sop', 'kpi', '考核', '绩效',
  '会议纪要', '内部', '培训通知', '报销', '请假', '原厂'];
const STUDY_KEYS = ['教程', '课程', '学习', '培训', '笔记', '书籍', '白皮书', '入门', '原理'];

export interface Plan { category: string; sub: string; reason: string }

export function plan(name: string, content: string | undefined, client: string | null): Plan {
  const s = `${name} ${(content ?? '').slice(0, 1200)}`.toLowerCase();
  const first = (keys: string[]) => keys.find((k) => s.includes(k.toLowerCase()));

  let k = first(PRIVATE_KEYS);
  if (k) return { category: '个人隐私资料', sub: '其他', reason: `命中「${k}」` };
  k = first(URGENT_KEYS);
  if (k) return { category: '紧急资料', sub: '待处理', reason: `命中「${k}」` };
  if (client) {
    const t = docType(name, content);
    return { category: '客户资料', sub: `${client}/${t}`, reason: `客户「${client}」＋${t}` };
  }
  k = first(COMPANY_KEYS);
  if (k) return { category: companyName(), sub: docType(name, content), reason: `命中「${k}」` };
  k = first(STUDY_KEYS);
  if (k) return { category: '学习资料', sub: docType(name, content), reason: `命中「${k}」` };
  return { category: companyName(), sub: docType(name, content), reason: '没匹配到客户，归公司资料' };
}

/** 客户匹配：别名优先，其次与目录名的词重合度 */
export function matchClient(name: string, clients: string[]): { client: string | null; score: number } {
  const lower = name.toLowerCase();
  for (const [k, v] of Object.entries(ALIAS)) {
    if (lower.includes(k) && clients.includes(v)) return { client: v, score: 12 };
  }
  const ts = tokens(name);
  let best: string | null = null;
  let bestScore = 0;
  for (const c of clients) {
    const ct = tokens(c.replace(/^\d+-/, ''));
    let s = 0;
    for (const t of ts) if (ct.has(t)) s += 1;
    if (s > bestScore) { bestScore = s; best = c; }
  }
  return { client: bestScore >= 1 ? best : null, score: bestScore };
}
