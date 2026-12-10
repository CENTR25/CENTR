// Admin-only: create/sync Mercado Pago preapproval_plans from subscription_plans.
//   { action: "sync_plans", plan_id?: uuid }   idempotent create / price+name sync
//   { action: "deactivate_plan", plan_id: uuid }  stop new signups for a plan
//   { action: "update_subscriber_prices", plan_id: uuid }  push plan price to live preapprovals
// The price always comes from the DB row, never from the request.
import { getAdmin, HttpError, json, mpEnv, readJson, requireAdmin, requireEnv, serveJson } from "../_shared/http.ts";
import { isUuid } from "../_shared/logic.ts";
import { MpError, mp, mpId } from "../_shared/mp.ts";
import { syncPlanLink } from "../_shared/plan_link.ts";

// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

serveJson(async (req) => {
  await requireAdmin(req);
  requireEnv("MP_ACCESS_TOKEN");
  const env = mpEnv();
  const body = await readJson(req);
  const action = body.action;
  const admin = getAdmin();

  if (action === "sync_plans") {
    // bounded: a handful of plans, capped with .limit(20) below
    let q = admin.from("subscription_plans").select("*").eq("audience", "trainer");
    if (body.plan_id !== undefined) {
      if (!isUuid(body.plan_id)) throw new HttpError(400, "plan_id invalido");
      q = q.eq("id", body.plan_id);
    }
    const { data: plans, error } = await q.order("price", { ascending: true }).limit(20);
    if (error) throw new HttpError(500, "Error de base de datos");
    if (!plans?.length) throw new HttpError(404, "No hay planes para sincronizar");
    const results = [];
    for (const p of plans) {
      try {
        results.push(await syncPlanLink(p, env));
      } catch (e) {
        console.error("mp-admin: plan sync failed", p.id, e instanceof MpError ? `mp_${e.status}` : "error");
        results.push({ plan_id: p.id, result: "error", error: e instanceof MpError ? `mp_${e.status}` : "error" });
      }
    }
    return json(req, { env, results });
  }

  if (action === "deactivate_plan") {
    if (!isUuid(body.plan_id)) throw new HttpError(400, "plan_id invalido");
    const { data: plan } = await admin.from("subscription_plans").select("id, mp_plan_id, mp_env").eq("id", body.plan_id).maybeSingle();
    if (!plan) throw new HttpError(404, "Plan no encontrado");
    if (plan.mp_plan_id && plan.mp_env === env) {
      await mp("PUT", `/preapproval_plan/${mpId(plan.mp_plan_id)}`, { status: "inactive" });
    }
    await admin.from("subscription_plans").update({ is_active: false }).eq("id", plan.id);
    return json(req, { ok: true });
  }

  // Push the plan's CURRENT db price to every live MP preapproval on the plan.
  // MP applies the new amount from the next charge. Price comes from the DB row,
  // never from the request. Manual (non-MP) subscriptions have no preapproval
  // and simply follow the plan price, so they are not touched here.
  if (action === "update_subscriber_prices") {
    if (!isUuid(body.plan_id)) throw new HttpError(400, "plan_id invalido");
    const { data: plan } = await admin.from("subscription_plans")
      .select("id, price, currency_id, price_is_placeholder").eq("id", body.plan_id).maybeSingle();
    if (!plan) throw new HttpError(404, "Plan no encontrado");
    const amount = Number(plan.price);
    if (plan.price_is_placeholder || !Number.isFinite(amount) || amount <= 0) {
      throw new HttpError(400, "Precio del plan invalido");
    }
    const currency = String(plan.currency_id ?? "ARS");
    // bounded: capped with .limit(200)
    const { data: subs, error } = await admin.from("trainer_subscriptions")
      .select("id, trainer_id, mp_preapproval_id")
      .eq("plan_id", plan.id).eq("source", "mp").eq("mp_env", env)
      .not("mp_preapproval_id", "is", null)
      .in("status", ["authorized", "pending", "paused", "past_due"])
      .limit(200);
    if (error) throw new HttpError(500, "Error de base de datos");

    const ids = [...new Set((subs ?? []).map((s) => s.trainer_id).filter(Boolean))];
    const names = new Map<string, string>();
    if (ids.length) {
      const { data: ts } = await admin.from("trainers").select("id, name").in("id", ids);
      for (const t of ts ?? []) names.set(String(t.id), String(t.name ?? ""));
    }

    const update = async (s: Row) => {
      const base = { subscription_id: s.id, trainer_name: names.get(String(s.trainer_id)) ?? null };
      try {
        const res = await mp<Row>("PUT", `/preapproval/${mpId(s.mp_preapproval_id)}`, {
          auto_recurring: { transaction_amount: amount, currency_id: currency },
        });
        const got = Number(((res.auto_recurring ?? {}) as Row).transaction_amount);
        if (got !== amount) return { ...base, result: "error", error: "mp_amount_mismatch" };
        return { ...base, result: "updated" };
      } catch (e) {
        const code = e instanceof MpError ? `mp_${e.status}` : "error";
        console.error("mp-admin: update_subscriber_prices failed", s.id, code);
        return { ...base, result: "error", error: code };
      }
    };

    const results: Row[] = [];
    const rows = subs ?? [];
    for (let i = 0; i < rows.length; i += 5) {
      results.push(...await Promise.all(rows.slice(i, i + 5).map(update)));
    }
    return json(req, {
      env,
      plan_id: plan.id,
      price: amount,
      updated: results.filter((r) => r.result === "updated").length,
      failed: results.filter((r) => r.result === "error").length,
      results,
    });
  }

  throw new HttpError(400, "Accion desconocida");
});
