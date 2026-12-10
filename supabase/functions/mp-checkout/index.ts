// Public landing checkout (no account yet). Pay first, account later:
//   { action: "link",   plan_id }              -> { init_point }  MP plan link, no form
//   { action: "status", preapproval_id }       -> { state, email? }  return page poll
//   { action: "claim",  preapproval_id, email } -> { state, email? }  only if MP gave no email
// The trainer account, plan and registration email are created by mp-webhook /
// mp-reconcile / a status pull ONLY after MP confirms a payment (claimCheckout
// in _shared/billing.ts). The payer email comes from the MP payment; the return
// page only asks for it when MP does not provide one.
import { getAdmin, HttpError, json, mpEnv, readJson, requireEnv, serveJson } from "../_shared/http.ts";
import { isEmail, isMpId, isUuid } from "../_shared/logic.ts";import { MpError } from "../_shared/mp.ts";
import { syncPreapproval } from "../_shared/billing.ts";
import { syncPlanLink } from "../_shared/plan_link.ts";

const maskEmail = (e: string) => {
  const [user, domain] = e.split("@");
  return `${user.slice(0, 2)}***@${domain}`;
};

/** Pull-sync the preapproval (the webhook may lag), then report its checkout state. */
async function checkoutState(preapprovalId: string) {
  let result = "";
  try {
    result = (await syncPreapproval(preapprovalId)).result;
  } catch (e) {
    console.error("mp-checkout: status sync failed", e instanceof MpError ? `mp_${e.status}` : (e as Error).message);
  }
  const { data: co, error } = await getAdmin().from("mp_checkouts")
    .select("status, email").eq("mp_preapproval_id", preapprovalId).eq("mp_env", mpEnv()).maybeSingle();
  if (error) throw new HttpError(503, "Error temporal, proba de nuevo");
  if (!co || co.status === "cancelled") return { state: "unknown" };
  if (co.status === "claimed") return { state: "claimed", email: maskEmail(co.email) };
  if (co.status === "needs_review") return { state: "review" };
  if (!co.email) return { state: result === "checkout_needs_email" ? "needs_email" : "pending" };
  return { state: "pending", email: maskEmail(co.email) };
}

serveJson(async (req) => {
  requireEnv("MP_ACCESS_TOKEN");
  const env = mpEnv();
  // Until Mercado Pago runs on production credentials, only local dev pages may
  // start a (sandbox) checkout; the live landing must never show one.
  if (env === "test" && !/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(req.headers.get("Origin") ?? "")) {
    throw new HttpError(503, "not_live");
  }
  const body = await readJson(req, 2048);
  const admin = getAdmin();

  if (body.action === "link") {
    if (!isUuid(body.plan_id)) throw new HttpError(400, "Plan invalido");
    const { data: plan } = await admin.from("subscription_plans").select("*").eq("id", body.plan_id).maybeSingle();
    if (!plan || plan.audience !== "trainer" || !plan.is_active) throw new HttpError(404, "Plan no disponible");
    try {
      const res = await syncPlanLink(plan, env);
      if (!res.init_point) throw new HttpError(404, "Plan no disponible");
      return json(req, { init_point: res.init_point });
    } catch (e) {
      if (e instanceof MpError) {
        console.error("mp-checkout: plan link failed", e.status);
        throw new HttpError(502, "Mercado Pago no esta disponible, proba de nuevo");
      }
      throw e;
    }
  }

  if (!isMpId(body.preapproval_id)) throw new HttpError(400, "Pago invalido");
  const preapprovalId = body.preapproval_id as string;

  if (body.action === "status") return json(req, await checkoutState(preapprovalId));

  if (body.action === "claim") {
    if (!isEmail(body.email)) throw new HttpError(400, "Ingresa un email valido");
    const email = (body.email as string).trim().toLowerCase();
    // Only fills a plan-link checkout that has no email yet (write-once). The
    // preapproval id is only known to the payer (MP's redirect back to us).
    const fill = async () => {
      const { data, error } = await admin.from("mp_checkouts").update({ email })
        .eq("mp_preapproval_id", preapprovalId).eq("mp_env", env).eq("status", "pending").is("email", null)
        .select("id");
      if (error) throw new HttpError(503, "Error temporal, proba de nuevo");
      return data?.length ?? 0;
    };
    // The row may not exist yet (webhook not in): a status pull creates it.
    let filled = await fill();
    if (!filled) {
      await checkoutState(preapprovalId);
      filled = await fill();
    }
    if (!filled) {
      // Already has an email (from MP or an earlier claim): just report the state.
      const state = await checkoutState(preapprovalId);
      if (state.state === "unknown") throw new HttpError(404, "No encontramos el pago");
      return json(req, state);
    }
    return json(req, await checkoutState(preapprovalId));
  }

  throw new HttpError(400, "Accion desconocida");
});
