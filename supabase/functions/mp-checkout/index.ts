// Public landing checkout (no account yet): { plan_id, email, name } -> { init_point }.
// Pay first, account later: this only records an mp_checkouts row and creates a
// pending MP preapproval (external_reference "checkout:<id>"). The trainer
// account, plan and registration email are created by mp-webhook / mp-reconcile
// ONLY after MP confirms a payment (claimCheckout in _shared/billing.ts).
import { getAdmin, HttpError, json, mpEnv, readJson, requireEnv, serveJson } from "../_shared/http.ts";
import { isEmail, isUuid } from "../_shared/logic.ts";
import { MpError, mp, mpId } from "../_shared/mp.ts";
import { CHECKOUT_PREFIX, createPreapproval } from "../_shared/billing.ts";

const backUrl = () => Deno.env.get("CHECKOUT_BACK_URL") ?? "https://prgs.app/?pago=ok";
const sha256Hex = async (v: string) =>
  Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(v))),
    (b) => b.toString(16).padStart(2, "0")).join("");
const MAX_PER_EMAIL_HOUR = 3;
const MAX_PER_IP_HOUR = 10;

serveJson(async (req) => {
  requireEnv("MP_ACCESS_TOKEN");
  const env = mpEnv();
  // Until Mercado Pago runs on production credentials, only local dev pages may
  // start a (sandbox) checkout; the live landing must never show one.
  if (env === "test" && !/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(req.headers.get("Origin") ?? "")) {
    throw new HttpError(503, "not_live");
  }
  const body = await readJson(req, 2048);

  if (!isUuid(body.plan_id)) throw new HttpError(400, "Plan invalido");
  if (!isEmail(body.email)) throw new HttpError(400, "Ingresa un email valido");
  const name = typeof body.name === "string" ? body.name.trim().replace(/\s+/g, " ").slice(0, 120) : "";
  if (name.length < 2) throw new HttpError(400, "Ingresa tu nombre");
  const email = (body.email as string).trim().toLowerCase();
  const admin = getAdmin();

  const { data: plan } = await admin.from("subscription_plans").select("*").eq("id", body.plan_id).maybeSingle();
  if (
    !plan || plan.audience !== "trainer" || !plan.is_active || plan.price_is_placeholder ||
    !(Number(plan.price) > 0) || (plan.mp_env != null && plan.mp_env !== env)
  ) throw new HttpError(404, "Plan no disponible");

  // Existing accounts subscribe from inside the app (their plan binds to them).
  const { data: existing } = await admin.from("profiles").select("id").eq("email", email).maybeSingle();
  if (existing) {
    throw new HttpError(409, "Ya tenes una cuenta con este email. Ingresa a PRGS y elegi tu plan desde la app");
  }

  // Rate limits (all attempts count, whatever their outcome).
  const ip = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0] ?? "").trim();
  const ipHash = ip ? await sha256Hex(`checkout:${ip}`) : null;
  const hourAgo = new Date(Date.now() - 3_600_000).toISOString();
  const [byEmail, byIp] = await Promise.all([
    admin.from("mp_checkouts").select("id", { count: "exact", head: true }).eq("email", email).gte("created_at", hourAgo),
    ipHash
      ? admin.from("mp_checkouts").select("id", { count: "exact", head: true }).eq("ip_hash", ipHash).gte("created_at", hourAgo)
      : Promise.resolve({ count: 0, error: null }),
  ]);
  if (byEmail.error || byIp.error) throw new HttpError(503, "Error temporal, proba de nuevo");
  if ((byEmail.count ?? 0) >= MAX_PER_EMAIL_HOUR || (byIp.count ?? 0) >= MAX_PER_IP_HOUR) {
    throw new HttpError(429, "Hiciste demasiados intentos. Proba de nuevo en una hora");
  }

  // Row first, then MP, so a crash never leaves an MP preapproval without a row.
  const { data: co, error: insErr } = await admin.from("mp_checkouts").insert({
    email, name, plan_id: plan.id, mp_env: env, ip_hash: ipHash,
  }).select("id").single();
  if (insErr || !co) throw new HttpError(500, "No se pudo iniciar el pago");
  const ref = CHECKOUT_PREFIX + co.id;

  let preapprovalId: string | null = null;
  try {
    const created = await createPreapproval({
      reason: `PRGS ${plan.name}`, externalReference: ref, payerEmail: email, backUrl: backUrl(), plan,
    });
    preapprovalId = created.preapprovalId;
    if (!created.initPoint) throw new HttpError(502, "Mercado Pago no devolvio un link de pago");
    const { error } = await admin.from("mp_checkouts").update({ mp_preapproval_id: preapprovalId }).eq("id", co.id);
    if (error) throw new HttpError(500, "No se pudo iniciar el pago");
    return json(req, { init_point: created.initPoint });
  } catch (e) {
    if (preapprovalId) {
      try {
        await mp("PUT", `/preapproval/${mpId(preapprovalId)}`, { status: "cancelled" });
      } catch (ce) {
        console.error("mp-checkout: orphan cancel failed", ce instanceof MpError ? `mp_${ce.status}` : "error");
      }
    }
    await admin.from("mp_checkouts").update({ status: "cancelled" }).eq("id", co.id).eq("status", "pending");
    if (e instanceof MpError) {
      console.error("mp-checkout: MP error", e.status);
      throw new HttpError(e.transient ? 502 : 422, e.transient
        ? "Mercado Pago no esta disponible, proba de nuevo"
        : "Mercado Pago rechazo la solicitud. Verifica el email");
    }
    throw e;
  }
});
