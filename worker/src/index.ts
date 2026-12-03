// Agogik server: receives shared tempo/dynamics curves (never audio), flags implausible ones,
// serves per-piece distributions, the public growth page, class invitations and the open dataset.

export interface Env {
  DB: D1Database;
  APP_STORE_URL: string;
  DATASET_DOI?: string;
  REPO_URL?: string;
}

const ENGINE_PREFIX = "agogik-core ";
const MAX_BEATS = 6000;
const REPO = "https://github.com/dokkoi-app/agogik";

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS pieces (
     key TEXT PRIMARY KEY,
     title TEXT NOT NULL,
     composer TEXT NOT NULL DEFAULT '',
     grid_beats INTEGER NOT NULL,
     catalog_id TEXT,
     created_day TEXT NOT NULL)`,
  `CREATE TABLE IF NOT EXISTS curves (
     id TEXT PRIMARY KEY,
     piece_key TEXT NOT NULL,
     kind TEXT NOT NULL,
     performer TEXT,
     year INTEGER,
     engine TEXT NOT NULL,
     repeat_mode TEXT NOT NULL,
     first_beat INTEGER NOT NULL,
     beat_count INTEGER NOT NULL,
     median_bpm REAL NOT NULL,
     confidence REAL NOT NULL,
     tempo TEXT NOT NULL,
     level TEXT NOT NULL,
     flagged INTEGER NOT NULL DEFAULT 0,
     flag_reason TEXT,
     delete_token_hash TEXT,
     created_day TEXT NOT NULL,
     in_dataset INTEGER NOT NULL DEFAULT 0)`,
  `CREATE INDEX IF NOT EXISTS curves_piece ON curves(piece_key, flagged)`,
  `CREATE INDEX IF NOT EXISTS curves_day ON curves(created_day)`,
];

let schemaReady: Promise<void> | null = null;
function ensureSchema(env: Env): Promise<void> {
  if (!schemaReady) {
    schemaReady = env.DB.batch(SCHEMA.map((s) => env.DB.prepare(s)))
      // databases created before the separate dataset consent: add the column once (fails harmlessly when present)
      .then(() => env.DB.prepare("ALTER TABLE curves ADD COLUMN in_dataset INTEGER NOT NULL DEFAULT 0").run().catch(() => undefined))
      .then(() => undefined);
    schemaReady.catch(() => (schemaReady = null));
  }
  return schemaReady;
}

const json = (data: unknown, status = 200, extra: Record<string, string> = {}) =>
  new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "access-control-allow-origin": "*",
      ...extra,
    },
  });

const html = (body: string, status = 200) =>
  new Response(body, { status, headers: { "content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300" } });

const today = () => new Date().toISOString().slice(0, 10);

async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function quantile(sorted: number[], q: number): number {
  if (sorted.length === 0) return NaN;
  const pos = (sorted.length - 1) * q;
  const lo = Math.floor(pos), hi = Math.ceil(pos);
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}
const median = (a: number[]) => quantile([...a].sort((x, y) => x - y), 0.5);

type Num = number | null;
interface CurveRow {
  id: string; piece_key: string; kind: string; performer: string | null; year: number | null;
  engine: string; repeat_mode: string; first_beat: number; beat_count: number; median_bpm: number;
  confidence: number; tempo: string; level: string; flagged: number; flag_reason: string | null; created_day: string;
  in_dataset: number;
}

// ---------- validation ----------
interface Submission {
  pieceKey: string; title: string; composer?: string; gridBeats: number; catalogId?: string;
  repeatMode: string; engine: string; confidence: number; firstBeat: number; tempo: Num[]; level: Num[];
  dataset?: boolean;   // separate consent: include in the open dataset (CC BY 4.0)
}

function validate(b: any): Submission | string {
  if (typeof b !== "object" || b === null) return "body";
  const str = (v: any, max: number) => typeof v === "string" && v.length > 0 && v.length <= max;
  if (!str(b.pieceKey, 40) || !/^[0-9a-f]{16}(-r)?$/.test(b.pieceKey)) return "pieceKey";
  if (!str(b.title, 200)) return "title";
  if (b.composer !== undefined && (typeof b.composer !== "string" || b.composer.length > 120)) return "composer";
  if (!Number.isInteger(b.gridBeats) || b.gridBeats < 2 || b.gridBeats > MAX_BEATS) return "gridBeats";
  if (b.catalogId !== undefined && !str(b.catalogId, 60)) return "catalogId";
  if (b.dataset !== undefined && typeof b.dataset !== "boolean") return "dataset";
  if (b.repeatMode !== "unfold" && b.repeatMode !== "none") return "repeatMode";
  if (!str(b.engine, 40) || !b.engine.startsWith(ENGINE_PREFIX)) return "engine";
  if (typeof b.confidence !== "number" || !(b.confidence >= 0 && b.confidence <= 1)) return "confidence";
  if (!Number.isInteger(b.firstBeat) || b.firstBeat < 0) return "firstBeat";
  if (!Array.isArray(b.tempo) || !Array.isArray(b.level) || b.tempo.length !== b.level.length) return "arrays";
  if (b.tempo.length < 8 || b.firstBeat + b.tempo.length > b.gridBeats) return "length";
  for (const v of b.tempo) if (!(v === null || (typeof v === "number" && Number.isFinite(v)))) return "tempo";
  for (const v of b.level) if (!(v === null || (typeof v === "number" && Number.isFinite(v)))) return "level";
  // values outside the plausible range are kept as gaps rather than rejected
  b.tempo = b.tempo.map((v: number | null) => (v !== null && v > 3 && v < 900 ? v : null));
  b.level = b.level.map((v: number | null) => (v === null ? null : Math.max(-89, Math.min(59, v))));
  return b as Submission;
}

function relTempo(tempo: Num[]): (number | null)[] {
  const v = tempo.filter((x): x is number => x !== null);
  const m = median(v);
  return tempo.map((x) => (x === null || !(m > 0) ? null : Math.log2(x / m)));
}

// ---------- distribution ----------
interface Dist {
  pieceKey: string; n: number; flagged: number;
  beats: { i: number; n: number; tempo: number[]; level: number[] }[];   // tempo: log2 ratio to own median; quantiles p10 p25 p50 p75 p90
  medianBPM: number[]; rubato: number[]; dynamicRange: number[];
  references: { performer: string | null; year: number | null; medianBPM: number; firstBeat: number; tempo: Num[]; level: Num[] }[];
}

function rubatoIndex(rel: (number | null)[]): number {
  const v = rel.filter((x): x is number => x !== null).map(Math.abs).sort((a, b) => a - b);
  return v.length ? quantile(v, 0.5) : 0;
}
function dynRange(level: Num[]): number {
  const v = level.filter((x): x is number => x !== null).sort((a, b) => a - b);
  return v.length ? quantile(v, 0.9) - quantile(v, 0.1) : 0;
}

async function distribution(env: Env, key: string): Promise<Dist> {
  const rows = await env.DB.prepare(
    "SELECT * FROM curves WHERE piece_key = ? ORDER BY created_day DESC LIMIT 3000").bind(key).all<CurveRow>();
  const all = rows.results ?? [];
  const selfOk = all.filter((r) => r.kind === "self" && r.flagged === 0);
  const piece = await env.DB.prepare("SELECT grid_beats FROM pieces WHERE key = ?").bind(key).first<{ grid_beats: number }>();
  const grid = piece?.grid_beats ?? 0;
  const perBeatT: number[][] = Array.from({ length: grid }, () => []);
  const perBeatL: number[][] = Array.from({ length: grid }, () => []);
  const medianBPM: number[] = [], rubato: number[] = [], dr: number[] = [];
  for (const r of selfOk) {
    const t: Num[] = JSON.parse(r.tempo), l: Num[] = JSON.parse(r.level);
    const rel = relTempo(t);
    rel.forEach((x, k) => { const i = r.first_beat + k; if (x !== null && i < grid) perBeatT[i].push(x); });
    l.forEach((x, k) => { const i = r.first_beat + k; if (x !== null && i < grid) perBeatL[i].push(x); });
    medianBPM.push(r.median_bpm); rubato.push(rubatoIndex(rel)); dr.push(dynRange(l));
  }
  const qs = [0.1, 0.25, 0.5, 0.75, 0.9];
  const beats = [];
  for (let i = 0; i < grid; i++) {
    if (perBeatT[i].length < 3) continue;
    const t = perBeatT[i].sort((a, b) => a - b), l = perBeatL[i].sort((a, b) => a - b);
    beats.push({ i, n: t.length, tempo: qs.map((q) => round(quantile(t, q), 4)), level: l.length ? qs.map((q) => round(quantile(l, q), 2)) : [] });
  }
  const references = all.filter((r) => r.kind === "reference").map((r) => ({
    performer: r.performer, year: r.year, medianBPM: r.median_bpm, firstBeat: r.first_beat,
    tempo: JSON.parse(r.tempo), level: JSON.parse(r.level),
  }));
  const sortN = (a: number[]) => a.map((x) => round(x, 4)).sort((x, y) => x - y);
  return { pieceKey: key, n: selfOk.length, flagged: all.filter((r) => r.flagged).length, beats,
           medianBPM: sortN(medianBPM), rubato: sortN(rubato), dynamicRange: sortN(dr), references };
}
const round = (x: number, d: number) => Math.round(x * 10 ** d) / 10 ** d;

// ---------- flags ----------
function flagsFor(sub: Submission, dist: Dist | null): string[] {
  const flags: string[] = [];
  if (sub.confidence < 0.5) flags.push("low-confidence");
  const rel = relTempo(sub.tempo);
  const vals = rel.filter((x): x is number => x !== null);
  const extreme = vals.filter((x) => Math.abs(x) > 1.2).length;
  if (vals.length < 8 || extreme / vals.length > 0.1) flags.push("implausible-tempo");
  if (dist && dist.n >= 8) {
    const devs: number[] = [];
    const byIndex = new Map(dist.beats.map((b) => [b.i, b]));
    rel.forEach((x, k) => {
      const b = byIndex.get(sub.firstBeat + k);
      if (x !== null && b) devs.push(Math.abs(x - b.tempo[2]));
    });
    if (devs.length >= 8 && median(devs) > 0.35) flags.push("outlier");
  }
  return flags;
}

// ---------- pages ----------
const STYLE = `
:root{color-scheme:light dark;--fg:#1c1c1e;--muted:#6e6e73;--line:#d1d1d6;--bg:#fff;--card:#f2f2f7;--accent:#3a5a8c}
@media (prefers-color-scheme:dark){:root{--fg:#f2f2f7;--muted:#98989f;--line:#38383a;--bg:#000;--card:#1c1c1e;--accent:#8fb0e0}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.6 -apple-system,BlinkMacSystemFont,"Hiragino Sans","Helvetica Neue",sans-serif}
main{max-width:760px;margin:0 auto;padding:40px 20px 80px}h1{font-size:30px;letter-spacing:.02em;margin:0 0 4px}h2{font-size:19px;margin:40px 0 10px}
.muted{color:var(--muted)}.card{background:var(--card);border-radius:14px;padding:18px 20px;margin:14px 0}
table{width:100%;border-collapse:collapse;font-size:15px}td,th{padding:9px 6px;border-bottom:1px solid var(--line);text-align:left;vertical-align:middle}
th{font-weight:600;color:var(--muted);font-size:13px}.num{text-align:right;font-variant-numeric:tabular-nums}
a{color:var(--accent)}.big{font-size:40px;font-weight:600;font-variant-numeric:tabular-nums}.btn{display:inline-block;background:var(--fg);color:var(--bg);padding:12px 20px;border-radius:12px;text-decoration:none;font-weight:600;margin:6px 8px 6px 0}
.btn.secondary{background:var(--card);color:var(--fg)}footer{margin-top:60px;font-size:13px;color:var(--muted)}svg{display:block}`;

function esc(s: string): string {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
}
function isJa(req: Request): boolean {
  const u = new URL(req.url);
  const l = u.searchParams.get("lang");
  if (l) return l === "ja";
  return (req.headers.get("accept-language") ?? "").toLowerCase().startsWith("ja");
}
function page(title: string, body: string, ja: boolean): string {
  return `<!doctype html><html lang="${ja ? "ja" : "en"}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><style>${STYLE}</style></head><body><main>${body}
<footer>Agogik · Sazame Works · <a href="/?lang=${ja ? "en" : "ja"}">${ja ? "English" : "日本語"}</a> · <a href="${REPO}">GitHub</a></footer></main></body></html>`;
}

function sparkline(points: number[], w = 120, h = 28): string {
  if (points.length < 2) return "";
  const max = Math.max(...points, 1);
  const step = w / (points.length - 1);
  const d = points.map((p, i) => `${i ? "L" : "M"}${(i * step).toFixed(1)},${(h - 2 - (p / max) * (h - 4)).toFixed(1)}`).join("");
  return `<svg width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" aria-hidden="true"><path d="${d}" fill="none" stroke="currentColor" stroke-width="1.6"/></svg>`;
}

function growthChart(days: { day: string; n: number }[], ja: boolean): string {
  if (days.length === 0) return `<p class="muted">${ja ? "まだ共有された演奏はありません。" : "No shared performances yet."}</p>`;
  let cum = 0;
  const pts = days.map((d) => ({ day: d.day, c: (cum += d.n) }));
  const w = 720, h = 180, pad = 28;
  const max = Math.max(...pts.map((p) => p.c), 1);
  const x = (i: number) => pad + (pts.length === 1 ? 0 : (i * (w - pad * 2)) / (pts.length - 1));
  const y = (c: number) => h - pad - (c / max) * (h - pad * 2);
  const d = pts.map((p, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(p.c).toFixed(1)}`).join("");
  const area = `${d}L${x(pts.length - 1).toFixed(1)},${h - pad}L${x(0).toFixed(1)},${h - pad}Z`;
  return `<svg viewBox="0 0 ${w} ${h}" width="100%" role="img" aria-label="growth">
<path d="${area}" fill="currentColor" opacity=".08"/><path d="${d}" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="${pad}" y="${h - 8}" font-size="12" fill="currentColor" opacity=".6">${pts[0].day}</text>
<text x="${w - pad}" y="${h - 8}" font-size="12" text-anchor="end" fill="currentColor" opacity=".6">${pts[pts.length - 1].day}</text>
<text x="${w - pad}" y="${y(max) - 6}" font-size="13" text-anchor="end" fill="currentColor">${max}</text></svg>`;
}

async function homePage(env: Env, req: Request): Promise<Response> {
  const ja = isJa(req);
  const pieces = await env.DB.prepare(
    `SELECT COALESCE(p.catalog_id, p.key) AS key, MIN(p.title) AS title, MIN(p.composer) AS composer,
            SUM(CASE WHEN c.kind='self' AND c.flagged=0 THEN 1 ELSE 0 END) AS n,
            SUM(CASE WHEN c.kind='reference' THEN 1 ELSE 0 END) AS refs
     FROM pieces p LEFT JOIN curves c ON c.piece_key = p.key
     GROUP BY COALESCE(p.catalog_id, p.key) ORDER BY n DESC, refs DESC, title LIMIT 200`).all<{ key: string; title: string; composer: string; n: number; refs: number }>();
  const days = await env.DB.prepare(
    "SELECT created_day AS day, COUNT(*) AS n FROM curves WHERE kind='self' AND flagged=0 GROUP BY created_day ORDER BY created_day").all<{ day: string; n: number }>();
  const perPieceDays = await env.DB.prepare(
    `SELECT COALESCE(p.catalog_id, c.piece_key) AS piece_key, c.created_day AS day, COUNT(*) AS n
     FROM curves c JOIN pieces p ON p.key = c.piece_key WHERE c.kind='self' AND c.flagged=0
     GROUP BY COALESCE(p.catalog_id, c.piece_key), c.created_day ORDER BY c.created_day`).all<{ piece_key: string; day: string; n: number }>();
  const series = new Map<string, number[]>();
  for (const r of perPieceDays.results ?? []) {
    const a = series.get(r.piece_key) ?? [];
    a.push((a[a.length - 1] ?? 0) + r.n);
    series.set(r.piece_key, a);
  }
  const total = (days.results ?? []).reduce((s, d) => s + d.n, 0);
  const refs = (pieces.results ?? []).reduce((s, p) => s + (p.refs ?? 0), 0);
  const rows = (pieces.results ?? []).map((p) => `<tr><td>${esc(p.title)}<br><span class="muted">${esc(p.composer)}</span></td>
<td class="num">${p.n ?? 0}</td><td class="num">${p.refs ?? 0}</td><td>${sparkline(series.get(p.key) ?? [])}</td></tr>`).join("");
  const body = ja ? `
<h1>Agogik</h1><p class="muted">演奏の「ゆらぎ」を測る。弾く人が増えるほど育つ、演奏解釈のデータベース。</p>
<div class="card"><div class="big">${total}</div><div class="muted">共有された演奏（音声は含みません。テンポと強弱の曲線だけ）</div></div>
<h2>演奏数の推移</h2><div class="card">${growthChart(days.results ?? [], ja)}</div>
<h2>曲ごとの演奏数</h2><table><tr><th>曲</th><th class="num">演奏</th><th class="num">名演奏</th><th>推移</th></tr>${rows}</table>
<p class="muted">数は Agogik で共有された演奏の数です（同じ端末からは曲ごとに最新の1件）。弾いた人全体の数ではありません。名演奏は著作権・著作隣接権の切れた録音（1925年以前の発売）から測った曲線です。照合に失敗したと見られる曲線は印を付けて分布から外しています。</p>
<h2>データと手法</h2><p><a href="/dataset?lang=ja">公開データセット（CC BY 4.0）</a> · <a href="${REPO}/blob/main/docs/DATA_FORMAT.md">データの形</a> · <a href="${REPO}/blob/main/docs/ACCURACY.md">照合の精度</a> · <a href="${REPO}/blob/main/paper/agogik.pdf">技術論文</a> · <a href="${REPO}/blob/main/docs/FOR_INSTITUTIONS.md">音大・音楽教室の方へ</a></p>
<p class="muted">合計 ${refs} 本の名演奏の曲線を含みます。</p>`
    : `
<h1>Agogik</h1><p class="muted">Measuring the breath of a performance. A database of musical interpretation that grows with every pianist.</p>
<div class="card"><div class="big">${total}</div><div class="muted">shared performances (no audio — tempo and dynamics curves only)</div></div>
<h2>Growth</h2><div class="card">${growthChart(days.results ?? [], ja)}</div>
<h2>Performances per piece</h2><table><tr><th>Piece</th><th class="num">Shared</th><th class="num">Historical</th><th>Trend</th></tr>${rows}</table>
<p class="muted">Counts are performances shared on Agogik (the latest one per device and piece), not all pianists. Historical curves are measured from recordings in the public domain (released 1925 or earlier). Curves that look like failed alignments are marked and left out of the distributions.</p>
<h2>Data and method</h2><p><a href="/dataset?lang=en">Open dataset (CC BY 4.0)</a> · <a href="${REPO}/blob/main/docs/DATA_FORMAT.md">Data format</a> · <a href="${REPO}/blob/main/docs/ACCURACY.md">Alignment accuracy</a> · <a href="${REPO}/blob/main/paper/agogik.pdf">Technical paper</a> · <a href="${REPO}/blob/main/docs/FOR_INSTITUTIONS.md#english">For conservatories and music schools</a></p>
<p class="muted">Includes ${refs} historical curves.</p>`;
  return html(page(ja ? "Agogik — 演奏解釈のデータベース" : "Agogik — a database of piano interpretation", body, ja));
}

function joinPage(env: Env, req: Request): Response {
  const ja = isJa(req);
  const u = new URL(req.url);
  const code = (u.searchParams.get("c") ?? "").replace(/[^A-Za-z0-9]/g, "").slice(0, 12);
  const name = (u.searchParams.get("n") ?? "").slice(0, 60);
  const deep = `agogik://join?c=${encodeURIComponent(code)}&n=${encodeURIComponent(name)}`;
  const body = ja ? `
<h1>${esc(name || "クラス")}</h1><p>Agogik のクラスに招待されています。</p>
<div class="card"><p>1. App Store から Agogik を入れる<br>2. 下の「Agogik で開く」を押すと、このクラスに参加します</p>
<a class="btn" href="${esc(env.APP_STORE_URL)}">App Store</a><a class="btn secondary" href="${esc(deep)}">Agogik で開く</a>
<p class="muted">開かない場合は、アプリの「クラス」でコード <b>${esc(code)}</b> を入れてください。</p></div>
<p class="muted">演奏の録音は端末から出ません。先生に届くのは、生徒が自分で送ったテンポと強弱の曲線だけです。</p>`
    : `
<h1>${esc(name || "Class")}</h1><p>You are invited to a class in Agogik.</p>
<div class="card"><p>1. Get Agogik from the App Store<br>2. Tap “Open in Agogik” to join this class</p>
<a class="btn" href="${esc(env.APP_STORE_URL)}">App Store</a><a class="btn secondary" href="${esc(deep)}">Open in Agogik</a>
<p class="muted">If it does not open, enter the code <b>${esc(code)}</b> under Class in the app.</p></div>
<p class="muted">Recordings never leave the device. The teacher only receives the tempo and dynamics curves a student chooses to send.</p>`;
  return html(page(ja ? "Agogik のクラスに招待されています" : "Agogik class invitation", body, ja));
}

function datasetPage(env: Env, req: Request): Response {
  const ja = isJa(req);
  const doi = env.DATASET_DOI ? `<a href="https://doi.org/${esc(env.DATASET_DOI)}">doi:${esc(env.DATASET_DOI)}</a>` : (ja ? "版ごとに Zenodo で DOI を付けて公開します。" : "Each release is archived on Zenodo with a DOI.");
  const body = ja ? `
<h1>Agogik 演奏解釈データセット</h1><p class="muted">ピアノ演奏の拍ごとのテンポと強弱。公開データセットへの提供を選んだ利用者の演奏と、権利の切れた名演奏から測ったもの。</p>
<div class="card"><p>ライセンス: <a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>（表示: Agogik contributors）<br>${doi}</p>
<p><a class="btn" href="/dataset/curves.csv">CSV</a><a class="btn secondary" href="/dataset/curves.jsonl">JSON Lines</a></p></div>
<p>項目・単位・記録のしかたは <a href="${REPO}/blob/main/docs/DATA_FORMAT.md">DATA_FORMAT.md</a>、照合の精度は <a href="${REPO}/blob/main/docs/ACCURACY.md">ACCURACY.md</a> にあります。印の付いた曲線（照合の失敗など）は flagged 列で分かるように含めています。</p>`
    : `
<h1>Agogik interpretation dataset</h1><p class="muted">Beat-level tempo and dynamics of piano performances — from users who chose to contribute to the open dataset, and measured from public-domain historical recordings.</p>
<div class="card"><p>License: <a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a> (attribution: Agogik contributors)<br>${doi}</p>
<p><a class="btn" href="/dataset/curves.csv">CSV</a><a class="btn secondary" href="/dataset/curves.jsonl">JSON Lines</a></p></div>
<p>Fields, units and conventions: <a href="${REPO}/blob/main/docs/DATA_FORMAT.md">DATA_FORMAT.md</a>. Alignment accuracy: <a href="${REPO}/blob/main/docs/ACCURACY.md">ACCURACY.md</a>. Flagged curves (e.g. failed alignments) are included and marked in the flagged column.</p>`;
  return html(page(ja ? "Agogik データセット" : "Agogik dataset", body, ja));
}

async function datasetExport(env: Env, format: "csv" | "jsonl"): Promise<Response> {
  const rows = await env.DB.prepare(
    `SELECT c.*, p.title, p.composer, p.grid_beats, p.catalog_id FROM curves c JOIN pieces p ON p.key = c.piece_key
     WHERE c.kind = 'reference' OR c.in_dataset = 1 ORDER BY c.piece_key, c.kind, c.id`).all<CurveRow & { title: string; composer: string; grid_beats: number; catalog_id: string | null }>();
  const list = rows.results ?? [];
  if (format === "jsonl") {
    const lines = list.map((r) => JSON.stringify({
      id: r.id, pieceKey: r.piece_key, catalogId: r.catalog_id, title: r.title, composer: r.composer, gridBeats: r.grid_beats,
      kind: r.kind, performer: r.performer, year: r.year, engine: r.engine, repeatMode: r.repeat_mode,
      firstBeat: r.first_beat, medianBPM: r.median_bpm, confidence: r.confidence, flagged: !!r.flagged, flagReason: r.flag_reason,
      sharedOn: r.created_day, tempoBPM: JSON.parse(r.tempo), levelRelDB: JSON.parse(r.level),
    }));
    return new Response(lines.join("\n") + "\n", { headers: { "content-type": "application/x-ndjson; charset=utf-8", "content-disposition": "attachment; filename=agogik-curves.jsonl", "access-control-allow-origin": "*" } });
  }
  const q = (s: string | null) => (s === null ? "" : /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s);
  const out = ["curve_id,piece_key,catalog_id,title,composer,kind,performer,year,engine,repeat_mode,confidence,flagged,flag_reason,shared_on,beat_index,tempo_bpm,level_rel_db"];
  for (const r of list) {
    const t: Num[] = JSON.parse(r.tempo), l: Num[] = JSON.parse(r.level);
    for (let k = 0; k < t.length; k++) {
      out.push([r.id, r.piece_key, q(r.catalog_id), q(r.title), q(r.composer), r.kind, q(r.performer), r.year ?? "", r.engine, r.repeat_mode,
        r.confidence.toFixed(3), r.flagged, q(r.flag_reason), r.created_day, r.first_beat + k, t[k] ?? "", l[k] ?? ""].join(","));
    }
  }
  return new Response(out.join("\n") + "\n", { headers: { "content-type": "text/csv; charset=utf-8", "content-disposition": "attachment; filename=agogik-curves.csv", "access-control-allow-origin": "*" } });
}

// ---------- router ----------
export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    const p = url.pathname;
    if (req.method === "OPTIONS") {
      return new Response(null, { headers: { "access-control-allow-origin": "*", "access-control-allow-methods": "GET,POST,PATCH,DELETE", "access-control-allow-headers": "content-type,x-delete-token" } });
    }
    try {
      await ensureSchema(env);
      if (p === "/" && req.method === "GET") return homePage(env, req);
      if (p === "/join" && req.method === "GET") return joinPage(env, req);
      if (p === "/dataset" && req.method === "GET") return datasetPage(env, req);
      if (p === "/dataset/curves.csv") return datasetExport(env, "csv");
      if (p === "/dataset/curves.jsonl") return datasetExport(env, "jsonl");
      if (p === "/v1/health") return json({ ok: true });

      if (p === "/v1/curves" && req.method === "POST") {
        const len = Number(req.headers.get("content-length") ?? "0");
        if (len > 400_000) return json({ error: "too large" }, 413);
        const sub = validate(await req.json().catch(() => null));
        if (typeof sub === "string") return json({ error: `invalid ${sub}` }, 400);
        await env.DB.prepare(
          "INSERT OR IGNORE INTO pieces (key, title, composer, grid_beats, catalog_id, created_day) VALUES (?, ?, ?, ?, ?, ?)")
          .bind(sub.pieceKey, sub.title.trim(), (sub.composer ?? "").trim(), sub.gridBeats, sub.catalogId ?? null, today()).run();
        const dist = await distribution(env, sub.pieceKey);
        const flags = flagsFor(sub, dist);
        const id = crypto.randomUUID();
        const token = crypto.randomUUID() + crypto.randomUUID();
        const vals = sub.tempo.filter((x): x is number => x !== null);
        await env.DB.prepare(
          `INSERT INTO curves (id, piece_key, kind, performer, year, engine, repeat_mode, first_beat, beat_count, median_bpm, confidence, tempo, level, flagged, flag_reason, delete_token_hash, created_day, in_dataset)
           VALUES (?, ?, 'self', NULL, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`)
          .bind(id, sub.pieceKey, sub.engine, sub.repeatMode, sub.firstBeat, sub.tempo.length, median(vals), sub.confidence,
            JSON.stringify(sub.tempo.map((x) => (x === null ? null : round(x, 2)))),
            JSON.stringify(sub.level.map((x) => (x === null ? null : round(x, 2)))),
            flags.length ? 1 : 0, flags.join(",") || null, await sha256(token), today(), sub.dataset ? 1 : 0).run();
        return json({ id, deleteToken: token, flagged: flags.length > 0, flags, dataset: !!sub.dataset });
      }

      const del = p.match(/^\/v1\/curves\/([0-9a-f-]{36})$/);
      if (del && req.method === "DELETE") {
        const token = req.headers.get("x-delete-token") ?? "";
        const r = await env.DB.prepare("DELETE FROM curves WHERE id = ? AND kind = 'self' AND delete_token_hash = ?")
          .bind(del[1], await sha256(token)).run();
        return json({ deleted: (r.meta?.changes ?? 0) > 0 });
      }
      if (del && req.method === "PATCH") {
        // change the open-dataset consent of one's own curve (same token as deletion)
        const body = await req.json().catch(() => null) as { dataset?: unknown } | null;
        if (!body || typeof body.dataset !== "boolean") return json({ error: "invalid dataset" }, 400);
        const token = req.headers.get("x-delete-token") ?? "";
        const r = await env.DB.prepare("UPDATE curves SET in_dataset = ? WHERE id = ? AND kind = 'self' AND delete_token_hash = ?")
          .bind(body.dataset ? 1 : 0, del[1], await sha256(token)).run();
        return json({ updated: (r.meta?.changes ?? 0) > 0, dataset: body.dataset });
      }

      const dm = p.match(/^\/v1\/pieces\/([0-9a-f]{16}(?:-r)?)\/distribution$/);
      if (dm && req.method === "GET") {
        const cache = caches.default;
        const hit = await cache.match(req);
        if (hit) return hit;
        const res = json(await distribution(env, dm[1]), 200, { "cache-control": "public, max-age=300" });
        ctx.waitUntil(cache.put(req, res.clone()));
        return res;
      }

      if (p === "/v1/stats" && req.method === "GET") {
        const r = await env.DB.prepare(
          "SELECT piece_key, COUNT(*) AS n FROM curves WHERE kind='self' AND flagged=0 GROUP BY piece_key").all<{ piece_key: string; n: number }>();
        return json({ pieces: r.results ?? [] }, 200, { "cache-control": "public, max-age=300" });
      }
      return json({ error: "not found" }, 404);
    } catch (e) {
      return json({ error: "server error" }, 500);
    }
  },
};
