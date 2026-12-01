// توليد أكواد التفعيل على السيرفر — المفتاح السري ما يطلع من السيرفر أبداً
// يتولّد المفتاح أول مرة ويُحفظ بجدول ما يوصله غير السيرفر (service role)
const SB = Deno.env.get("SUPABASE_URL") ?? "";
const SK = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const ANON = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const db = (path: string, init: RequestInit = {}) =>
  fetch(`${SB}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: SK, Authorization: `Bearer ${SK}`, "Content-Type": "application/json", ...(init.headers ?? {}) },
  });
const b64u = (u: Uint8Array) => btoa(String.fromCharCode(...u)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

let cached: { priv: CryptoKey; pub: JsonWebKey } | null = null;
async function keys() {
  if (cached) return cached;
  let rows = await (await db("signing_keys?id=eq.1&select=priv,pub")).json();
  if (!Array.isArray(rows)) throw new Error("db: " + JSON.stringify(rows));
  if (!rows.length) {
    const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
    const priv = await crypto.subtle.exportKey("jwk", kp.privateKey);
    const pub = await crypto.subtle.exportKey("jwk", kp.publicKey);
    // on_conflict يحمي إذا طلبين بنفس اللحظة: يبقى أول مفتاح انحفظ
    await db("signing_keys?on_conflict=id", {
      method: "POST",
      headers: { Prefer: "resolution=ignore-duplicates,return=minimal" },
      body: JSON.stringify({ id: 1, priv, pub }),
    });
    rows = await (await db("signing_keys?id=eq.1&select=priv,pub")).json();
  }
  const { priv, pub } = rows[0];
  cached = {
    priv: await crypto.subtle.importKey("jwk", priv, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]),
    pub: { kty: pub.kty, crv: pub.crv, x: pub.x, y: pub.y },
  };
  return cached;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const url = new URL(req.url);
    // المفتاح العام (مو سري) — يُستخدم بالتطبيق للتحقق من الأكواد
    if (req.method === "GET" && url.searchParams.get("pub") === "1") return json((await keys()).pub);
    if (req.method !== "POST") return json({ error: "method" }, 405);

    // لازم يكون أدمن: نسأل قاعدة البيانات بتوكن المستخدم نفسه
    const auth = req.headers.get("authorization") ?? "";
    const r = await fetch(`${SB}/rest/v1/rpc/is_admin`, {
      method: "POST",
      headers: { apikey: ANON, Authorization: auth, "Content-Type": "application/json" },
      body: "{}",
    });
    if (!r.ok || (await r.json()) !== true) return json({ error: "not_admin" }, 403);

    const { accId, exp } = await req.json();
    if (!/^\d{1,12}$/.test(String(accId)) || !/^\d{4}-\d{2}-\d{2}$/.test(String(exp)) || isNaN(Date.parse(exp)))
      return json({ error: "bad_input" }, 400);
    const sig = new Uint8Array(
      await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, (await keys()).priv, new TextEncoder().encode(`DAFTER|${accId}|${exp}`)),
    );
    return json({ code: `DFR-${exp.replace(/-/g, "")}-${b64u(sig)}` });
  } catch (e) {
    console.error(e);
    return json({ error: "server" }, 500);
  }
});
