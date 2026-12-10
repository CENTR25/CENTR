// MP preapproval_plan per subscription_plans row (the landing "plan link").
// Used by mp-admin (sync_plans) and mp-checkout (lazy create on click).
// The price always comes from the DB row, never from a request.
import { getAdmin, HttpError } from "./http.ts";
import { MpError, mp, mpId, safeInitPoint } from "./mp.ts";

// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

// MP appends ?preapproval_id=<id> when it sends the payer back here.
export const planLinkBackUrl = () => Deno.env.get("CHECKOUT_BACK_URL") ?? "https://prgs.app/?pago=ok";

function desired(plan: Row, env: string) {
  const prefix = env === "test" ? "[TEST] " : "";
  return {
    reason: `${prefix}PRGS ${plan.name}${plan.max_students ? ` (${plan.max_students} alumnos)` : ""}`.slice(0, 200),
    amount: Number(plan.price),
    currency: String(plan.currency_id ?? "ARS"),
    frequency: Number(plan.frequency ?? 1),
    frequencyType: String(plan.frequency_type ?? "months"),
  };
}

export type PlanSyncResult = {
  plan_id: string;
  result: "created" | "updated" | "unchanged" | "skipped_placeholder_price" | "skipped_invalid_price";
  mp_plan_id?: string;
  init_point?: string;
};

/** Idempotent create / price+name+back_url sync of the plan's MP preapproval_plan. */
export async function syncPlanLink(plan: Row, env: "test" | "prod"): Promise<PlanSyncResult> {
  const d = desired(plan, env);
  if (plan.price_is_placeholder) return { plan_id: plan.id, result: "skipped_placeholder_price" };
  if (!Number.isFinite(d.amount) || d.amount <= 0) return { plan_id: plan.id, result: "skipped_invalid_price" };
  const autoRecurring = {
    frequency: d.frequency,
    frequency_type: d.frequencyType,
    transaction_amount: d.amount,
    currency_id: d.currency,
  };
  const backUrl = planLinkBackUrl();
  const admin = getAdmin();

  const create = async (): Promise<PlanSyncResult> => {
    const created = await mp<Row>("POST", "/preapproval_plan", {
      reason: d.reason,
      auto_recurring: autoRecurring,
      back_url: backUrl,
    }, `plan-${plan.id}-${env}-${d.amount}`);
    const initPoint = safeInitPoint(created.init_point);
    if (!created.id || !initPoint) throw new HttpError(502, "Respuesta invalida de Mercado Pago");
    const { error } = await admin.from("subscription_plans").update({
      mp_plan_id: String(created.id),
      mp_init_point: initPoint,
      mp_env: env,
      is_active: true,
    }).eq("id", plan.id);
    if (error) {
      console.error("plan_link: db update failed after MP create", plan.id, String(created.id));
      throw new HttpError(500, "No se pudo guardar el plan (id MP en logs)");
    }
    return { plan_id: plan.id, result: "created", mp_plan_id: String(created.id), init_point: initPoint };
  };

  if (!plan.mp_plan_id || plan.mp_env !== env) return await create();

  // Already linked in this env: read, then PUT only if something differs.
  let remote: Row;
  try {
    remote = await mp<Row>("GET", `/preapproval_plan/${mpId(plan.mp_plan_id)}`);
  } catch (e) {
    if (e instanceof MpError && e.status === 404) return await create();
    throw e;
  }
  const initPoint = safeInitPoint(remote.init_point) ?? safeInitPoint(plan.mp_init_point);
  if (!initPoint) throw new HttpError(502, "Respuesta invalida de Mercado Pago");
  const ar = (remote.auto_recurring ?? {}) as Row;
  const same = Number(ar.transaction_amount) === d.amount && ar.currency_id === d.currency &&
    Number(ar.frequency) === d.frequency && ar.frequency_type === d.frequencyType &&
    remote.reason === d.reason && remote.status === "active" && remote.back_url === backUrl;
  if (same) {
    if (!plan.is_active) await admin.from("subscription_plans").update({ is_active: true }).eq("id", plan.id);
    return { plan_id: plan.id, result: "unchanged", mp_plan_id: plan.mp_plan_id, init_point: initPoint };
  }
  // NOTE: MP docs say plan edits do not change existing subscriptions.
  await mp("PUT", `/preapproval_plan/${mpId(plan.mp_plan_id)}`, {
    reason: d.reason,
    auto_recurring: autoRecurring,
    back_url: backUrl,
    status: "active",
  });
  await admin.from("subscription_plans").update({ is_active: true }).eq("id", plan.id);
  return { plan_id: plan.id, result: "updated", mp_plan_id: plan.mp_plan_id, init_point: initPoint };
}
