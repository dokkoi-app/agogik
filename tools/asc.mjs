#!/usr/bin/env node
// App Store Connect API for Agogik: version texts, screenshots, build, submission.
//   node tools/asc.mjs texts   release-notes/1.0.json
//   node tools/asc.mjs shots   tools/screenshots
//   node tools/asc.mjs iap     tools/screenshots/review-plan.png   (review screenshot of the subscriptions)
//   node tools/asc.mjs submit  1.0 <buildNumber>
//   node tools/asc.mjs check
// API key (Agogik's own, App Manager): env ASC_KEY_ID / ASC_ISSUER_ID / ASC_PRIVATE_KEY_PATH (or ASC_PRIVATE_KEY),
// otherwise the login-keychain items "agogik-asc" (key-id, issuer-id, private-key) saved by tools/asc-key.sh.
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";

const BUNDLE_ID = "com.agogik.Agogik";
const API = "https://api.appstoreconnect.apple.com";

function keychain(service, account) {
  try {
    const args = ["find-generic-password", "-s", service, "-w"];
    if (account) args.splice(3, 0, "-a", account);
    const v = execFileSync("security", args, { stdio: ["ignore", "pipe", "ignore"] }).toString().trim();
    // `security -w` prints multi-line secrets (the .p8 key) as hex
    if (/^([0-9a-f]{2})+$/i.test(v) && v.length > 64) {
      const t = Buffer.from(v, "hex").toString("utf8");
      if (t.includes("PRIVATE KEY")) return t.trim();
    }
    return v;
  } catch { return null; }
}

/** Reuse the keychain items that the other apps' asc-notes.mjs reads (same Mac, same API key). */
function keyFromSiblingTools() {
  const desktop = path.join(os.homedir(), "Desktop");
  let files = [];
  try {
    for (const d of fs.readdirSync(desktop)) {
      const f = path.join(desktop, d, "tools", "asc-notes.mjs");
      if (fs.existsSync(f)) files.push(f);
    }
  } catch {}
  for (const f of files) {
    const src = fs.readFileSync(f, "utf8");
    // every `security find-generic-password ... -s X [-a Y]` call in that script
    const calls = [...src.matchAll(/find-generic-password[^\n]*/g)].map((m) => m[0]);
    const found = {};
    for (const c of calls) {
      const s = c.match(/["'`]-s["'`]\s*,\s*["'`]([^"'`]+)["'`]|-s\s+["']?([\w.@-]+)/);
      const a = c.match(/["'`]-a["'`]\s*,\s*["'`]([^"'`]+)["'`]|-a\s+["']?([\w.@-]+)/);
      const service = s && (s[1] || s[2]);
      const account = a && (a[1] || a[2]);
      if (!service) continue;
      const v = keychain(service, account);
      if (!v) continue;
      const hint = `${service} ${account ?? ""}`.toLowerCase();
      if (v.includes("BEGIN PRIVATE KEY")) found.key = v;
      else if (/^[0-9a-f]{8}-[0-9a-f]{4}-/.test(v)) found.issuer = v;
      else if (/^[A-Z0-9]{10}$/.test(v)) found.kid = v;
      else if (hint.includes("issuer")) found.issuer = v;
      else if (hint.includes("key")) found.kid = found.kid ?? v;
    }
    if (found.key && found.issuer && found.kid) return found;
  }
  return null;
}

function credentials() {
  if (process.env.ASC_KEY_ID && process.env.ASC_ISSUER_ID && (process.env.ASC_PRIVATE_KEY || process.env.ASC_PRIVATE_KEY_PATH)) {
    return { kid: process.env.ASC_KEY_ID, issuer: process.env.ASC_ISSUER_ID,
             key: process.env.ASC_PRIVATE_KEY ?? fs.readFileSync(process.env.ASC_PRIVATE_KEY_PATH, "utf8") };
  }
  const kid = keychain("agogik-asc", "key-id"), issuer = keychain("agogik-asc", "issuer-id"), key = keychain("agogik-asc", "private-key");
  if (kid && issuer && key) return { kid, issuer, key };
  console.error("App Store Connect API key not found. Run once:  bash tools/asc-key.sh");
  process.exit(2);
}

const cred = credentials();
function token() {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg: "ES256", kid: cred.kid, typ: "JWT" });
  const body = b64({ iss: cred.issuer, iat: now, exp: now + 15 * 60, aud: "appstoreconnect-v1" });
  const sig = crypto.sign("sha256", Buffer.from(`${head}.${body}`), { key: cred.key, dsaEncoding: "ieee-p1363" });
  return `${head}.${body}.${sig.toString("base64url")}`;
}

async function api(method, p, body) {
  const res = await fetch(p.startsWith("http") ? p : API + p, {
    method, headers: { Authorization: `Bearer ${token()}`, "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`${method} ${p} -> ${res.status}\n${text}`);
  return text ? JSON.parse(text) : {};
}

async function app() {
  const r = await api("GET", `/v1/apps?filter[bundleId]=${BUNDLE_ID}`);
  if (!r.data.length) throw new Error(`App ${BUNDLE_ID} is not registered in App Store Connect yet.`);
  return r.data[0];
}

/** Takes a version that is waiting for (or in) review back out, so its screenshots and texts can be replaced. */
async function unlock(appId) {
  const subs = (await api("GET", `/v1/reviewSubmissions?filter[app]=${appId}&filter[platform]=IOS&limit=20`)).data;
  let cancelled = false;
  for (const s of subs) {
    if (["WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"].includes(s.attributes.state)) {
      await api("PATCH", `/v1/reviewSubmissions/${s.id}`, { data: { type: "reviewSubmissions", id: s.id, attributes: { canceled: true } } });
      console.log(`removed review submission ${s.id} (${s.attributes.state}) from review`);
      cancelled = true;
    }
  }
  if (!cancelled) return;
  for (let i = 0; i < 40; i++) {
    const vs = (await api("GET", `/v1/apps/${appId}/appStoreVersions?filter[platform]=IOS&limit=20`)).data;
    if (!vs.some((x) => ["WAITING_FOR_REVIEW", "IN_REVIEW"].includes(x.attributes.appStoreState))) return;
    console.log("waiting for the version to leave review…");
    await new Promise((r) => setTimeout(r, 15_000));
  }
  throw new Error("the version is still in review after 10 minutes; run again later");
}

async function editableVersion(appId, versionString) {
  await unlock(appId);
  const r = await api("GET", `/v1/apps/${appId}/appStoreVersions?filter[platform]=IOS&limit=20`);
  const editable = ["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"];
  let v = r.data.find((x) => x.attributes.versionString === versionString && editable.includes(x.attributes.appStoreState));
  if (!v) v = r.data.find((x) => editable.includes(x.attributes.appStoreState));
  if (!v) {
    v = (await api("POST", "/v1/appStoreVersions", { data: { type: "appStoreVersions",
      attributes: { platform: "IOS", versionString }, relationships: { app: { data: { type: "apps", id: appId } } } } })).data;
  } else if (v.attributes.versionString !== versionString) {
    v = (await api("PATCH", `/v1/appStoreVersions/${v.id}`, { data: { type: "appStoreVersions", id: v.id, attributes: { versionString } } })).data;
  }
  return v;
}

async function localizations(versionId) {
  return (await api("GET", `/v1/appStoreVersions/${versionId}/appStoreVersionLocalizations?limit=50`)).data;
}

async function texts(file) {
  const notes = JSON.parse(fs.readFileSync(file, "utf8"));
  const a = await app();
  const v = await editableVersion(a.id, notes.version);
  const locs = await localizations(v.id);
  const support = notes.supportUrl ?? "https://github.com/dokkoi-app/agogik";
  for (const [locale, t] of Object.entries(notes.localizations)) {
    const attrs = { description: t.description, keywords: t.keywords, promotionalText: t.promotionalText, supportUrl: support };
    if (notes.marketingUrl) attrs.marketingUrl = notes.marketingUrl;
    if (t.whatsNew) attrs.whatsNew = t.whatsNew;
    const existing = locs.find((l) => l.attributes.locale === locale);
    if (existing) {
      await api("PATCH", `/v1/appStoreVersionLocalizations/${existing.id}`, { data: { type: "appStoreVersionLocalizations", id: existing.id, attributes: attrs } });
    } else {
      await api("POST", "/v1/appStoreVersionLocalizations", { data: { type: "appStoreVersionLocalizations",
        attributes: { locale, ...attrs }, relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: v.id } } } } });
    }
    console.log(`texts: ${locale} ok`);
  }
  // app-level name and subtitle
  const infos = (await api("GET", `/v1/apps/${a.id}/appInfos`)).data;
  const info = infos.find((i) => ["PREPARE_FOR_SUBMISSION", "WAITING_FOR_REVIEW", "DEVELOPER_REJECTED", "REJECTED"].includes(i.attributes.appStoreState ?? i.attributes.state)) ?? infos[0];
  const infoLocs = (await api("GET", `/v1/appInfos/${info.id}/appInfoLocalizations`)).data;
  for (const [locale, t] of Object.entries(notes.localizations)) {
    const attrs = { name: t.name, subtitle: t.subtitle };
    if (notes.privacyPolicyUrl) attrs.privacyPolicyUrl = notes.privacyPolicyUrl;
    const ex = infoLocs.find((l) => l.attributes.locale === locale);
    try {
      if (ex) await api("PATCH", `/v1/appInfoLocalizations/${ex.id}`, { data: { type: "appInfoLocalizations", id: ex.id, attributes: attrs } });
      else await api("POST", "/v1/appInfoLocalizations", { data: { type: "appInfoLocalizations", attributes: { locale, ...attrs },
        relationships: { appInfo: { data: { type: "appInfos", id: info.id } } } } });
      console.log(`name/subtitle: ${locale} ok`);
    } catch (e) { console.log(`name/subtitle: ${locale} skipped (${String(e).split("\n")[0]})`); }
  }
}

const DISPLAY = { iphone: "APP_IPHONE_67", ipad: "APP_IPAD_PRO_3GEN_129" };
const LOCALE_DIR = { "en-US": "en", ja: "ja" };

async function uploadScreenshot(setId, file) {
  const data = fs.readFileSync(file);
  const r = (await api("POST", "/v1/appScreenshots", { data: { type: "appScreenshots",
    attributes: { fileName: path.basename(file), fileSize: data.length },
    relationships: { appScreenshotSet: { data: { type: "appScreenshotSets", id: setId } } } } })).data;
  for (const op of r.attributes.uploadOperations) {
    const headers = Object.fromEntries((op.requestHeaders ?? []).map((h) => [h.name, h.value]));
    const res = await fetch(op.url, { method: op.method, headers, body: data.subarray(op.offset, op.offset + op.length) });
    if (!res.ok) throw new Error(`upload ${file}: ${res.status}`);
  }
  const md5 = crypto.createHash("md5").update(data).digest("hex");
  await api("PATCH", `/v1/appScreenshots/${r.id}`, { data: { type: "appScreenshots", id: r.id, attributes: { uploaded: true, sourceFileChecksum: md5 } } });
}

async function shots(dir, file) {
  const a = await app();
  const notes = JSON.parse(fs.readFileSync(file, "utf8"));
  const v = await editableVersion(a.id, notes.version);
  const locs = await localizations(v.id);
  for (const l of locs) {
    const sub = LOCALE_DIR[l.attributes.locale];
    if (!sub) continue;
    const sets = (await api("GET", `/v1/appStoreVersionLocalizations/${l.id}/appScreenshotSets`)).data;
    for (const [device, type] of Object.entries(DISPLAY)) {
      const folder = path.join(dir, sub, device);
      if (!fs.existsSync(folder)) continue;
      const files = fs.readdirSync(folder).filter((f) => f.endsWith(".png")).sort().map((f) => path.join(folder, f));
      let set = sets.find((s) => s.attributes.screenshotDisplayType === type);
      if (!set) {
        set = (await api("POST", "/v1/appScreenshotSets", { data: { type: "appScreenshotSets", attributes: { screenshotDisplayType: type },
          relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: l.id } } } } })).data;
      }
      const old = (await api("GET", `/v1/appScreenshotSets/${set.id}/appScreenshots`)).data;
      for (const o of old) await api("DELETE", `/v1/appScreenshots/${o.id}`);
      for (const f of files) await uploadScreenshot(set.id, f);
      console.log(`screenshots: ${l.attributes.locale} ${device} ${files.length}`);
    }
  }
}

/** The plans the app sells (monthly and 6 months). */
const PLAN_IDS = ["com.agogik.Agogik.teacher.monthly", "com.agogik.Agogik.teacher.halfyear"];

/** The app's subscriptions (Teacher plan), with their state. */
async function subscriptions(appId) {
  const r = await api("GET", `/v1/apps/${appId}/subscriptionGroups?include=subscriptions&limit=10`);
  return (r.included ?? []).filter((x) => x.type === "subscriptions");
}

/** Uploads the review screenshot to every subscription that has none yet. */
async function iap(file) {
  if (!fs.existsSync(file)) { console.log(`no ${file}: subscriptions left as they are`); return; }
  const a = await app();
  const data = fs.readFileSync(file);
  for (const sub of await subscriptions(a.id)) {
    if (!PLAN_IDS.includes(sub.attributes.productId)) continue;
    const cur = (await api("GET", `/v1/subscriptions/${sub.id}/appStoreReviewScreenshot`)).data;
    if (cur) await api("DELETE", `/v1/subscriptionAppStoreReviewScreenshots/${cur.id}`);
    const r = (await api("POST", "/v1/subscriptionAppStoreReviewScreenshots", { data: { type: "subscriptionAppStoreReviewScreenshots",
      attributes: { fileName: path.basename(file), fileSize: data.length },
      relationships: { subscription: { data: { type: "subscriptions", id: sub.id } } } } })).data;
    for (const op of r.attributes.uploadOperations) {
      const headers = Object.fromEntries((op.requestHeaders ?? []).map((h) => [h.name, h.value]));
      const res = await fetch(op.url, { method: op.method, headers, body: data.subarray(op.offset, op.offset + op.length) });
      if (!res.ok) throw new Error(`upload review screenshot: ${res.status}`);
    }
    const md5 = crypto.createHash("md5").update(data).digest("hex");
    await api("PATCH", `/v1/subscriptionAppStoreReviewScreenshots/${r.id}`, { data: { type: "subscriptionAppStoreReviewScreenshots", id: r.id,
      attributes: { uploaded: true, sourceFileChecksum: md5 } } });
    console.log(`review screenshot: ${sub.attributes.productId} uploaded`);
  }
}

/** Subscriptions ready for review go in with the app version (the first ones must). */
async function submitSubscriptions(appId) {
  for (const sub of await subscriptions(appId)) {
    if (!PLAN_IDS.includes(sub.attributes.productId)) continue;
    if (sub.attributes.state !== "READY_TO_SUBMIT") { console.log(`subscription ${sub.attributes.productId}: ${sub.attributes.state}`); continue; }
    await api("POST", "/v1/subscriptionSubmissions", { data: { type: "subscriptionSubmissions",
      relationships: { subscription: { data: { type: "subscriptions", id: sub.id } } } } });
    console.log(`subscription ${sub.attributes.productId}: submitted with the version`);
  }
}

async function submit(versionString, buildNumber) {
  const a = await app();
  const v = await editableVersion(a.id, versionString);
  let build;
  for (let i = 0; i < 90; i++) {
    const r = await api("GET", `/v1/builds?filter[app]=${a.id}&filter[version]=${buildNumber}&filter[preReleaseVersion.version]=${versionString}`);
    build = r.data[0];
    const state = build?.attributes.processingState;
    if (state === "VALID") break;
    if (state === "INVALID" || state === "FAILED") throw new Error(`build ${buildNumber} processing ${state}`);
    console.log(`waiting for build ${buildNumber} (${state ?? "not visible yet"})…`);
    await new Promise((r) => setTimeout(r, 30_000));
  }
  if (build?.attributes.processingState !== "VALID") throw new Error("build did not finish processing in 45 minutes; run again later");
  await api("PATCH", `/v1/appStoreVersions/${v.id}/relationships/build`, { data: { type: "builds", id: build.id } });
  console.log(`build ${buildNumber} attached to ${versionString}`);
  await submitSubscriptions(a.id);
  const open = (await api("GET", `/v1/reviewSubmissions?filter[app]=${a.id}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW&limit=5`)).data;
  const sub = open[0] ?? (await api("POST", "/v1/reviewSubmissions", { data: { type: "reviewSubmissions", attributes: { platform: "IOS" },
    relationships: { app: { data: { type: "apps", id: a.id } } } } })).data;
  const items = (await api("GET", `/v1/reviewSubmissions/${sub.id}/items`)).data;
  if (!items.length) await api("POST", "/v1/reviewSubmissionItems", { data: { type: "reviewSubmissionItems",
    relationships: { reviewSubmission: { data: { type: "reviewSubmissions", id: sub.id } },
                     appStoreVersion: { data: { type: "appStoreVersions", id: v.id } } } } });
  await api("PATCH", `/v1/reviewSubmissions/${sub.id}`, { data: { type: "reviewSubmissions", id: sub.id, attributes: { submitted: true } } });
  console.log(`submitted ${versionString} (${buildNumber}) for review`);
}

/** Exit 3 when something only the account holder can answer is still open (Content Rights). */
async function check() {
  const a = await app();
  if (!a.attributes.contentRightsDeclaration) { console.log("content rights not answered"); process.exit(3); }
  console.log("ok");
}

const [cmd, ...rest] = process.argv.slice(2);
try {
  if (cmd === "texts") await texts(rest[0] ?? "release-notes/1.0.json");
  else if (cmd === "shots") await shots(rest[0] ?? "tools/screenshots", rest[1] ?? "release-notes/1.0.json");
  else if (cmd === "iap") await iap(rest[0] ?? "tools/screenshots/review-plan.png");
  else if (cmd === "submit") await submit(rest[0], rest[1]);
  else if (cmd === "check") await check();
  else if (cmd === "key") { credentials(); console.log("ok"); }
  else { console.error("usage: asc.mjs texts|shots|submit|check"); process.exit(1); }
} catch (e) {
  console.error(String(e));
  process.exit(1);
}
