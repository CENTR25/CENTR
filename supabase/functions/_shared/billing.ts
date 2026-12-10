// Re-fetch-and-sync logic used by mp-webhook, mp-manage and mp-reconcile.
// Rule: the MP API (queried with OUR token) is the only source of truth; webhook
// bodies are never trusted. Rows with source = 'manual' are never modified.
import { getAdmin, HttpError, mpEnv } from "./http.ts";
import { issueInvite, provisionUser } from "./invite.ts";
import { MpError, mp, mpId, safeInitPoint } from "./mp.ts";
import {
  computeSubscriptionState,
  type ExistingSub,
  authorizedPaymentToRecord,
  isEmail,
  isMpId,
  isUuid,
  mapAuthorizedPayment,
  mapPaymentStatus,
  parseExternalReference,
  payerEmailToBackfill,
} from "./logic.ts";

// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

export type SyncResult =
  | { result: "synced"; subscriptionId: string; status: string }
  | { result: "not_found" } // MP 404
  | { result: "unmatched" } // no row / unparseable external_reference
  | { result: "skipped_manual" }
  | { result: "checkout_unpaid" } // landing checkout, no MP-confirmed payment yet
  | { result: "checkout_review" } // landing checkout email already has an account
  | { result: "checkout_needs_email" } // paid via plan link, MP gave no payer email
  | { result: "env_mismatch" }
  | { result: "unknown_status" };

const graceDays = () => {
  const n = Number(Deno.env.get("MP_GRACE_DAYS") ?? 5);
  return Number.isFinite(n) && n >= 0 && n <= 30 ? n : 5;
};

async function findRow(preapprovalId: string, ref: string | null): Promise<Row | null> {
  const admin = getAdmin();
  const a = await admin.from("trainer_subscriptions").select("*").eq("mp_preapproval_id", preapprovalId).maybeSingle();
  if (a.error) throw new Error("db_select_failed");
  if (a.data) return a.data;
  if (ref) {
    const b = await admin.from("trainer_subscriptions").select("*").eq("external_reference", ref).maybeSingle();
    if (b.error) throw new Error("db_select_failed");
    return b.data ?? null;
  }
  return null;
}

/** Create the local row from a preapproval we created (insert may have been lost). */
async function adoptRow(preapprovalId: string, ref: string): Promise<Row | null> {
  const parsed = parseExternalReference(ref);
  if (!parsed) return null;
  const admin = getAdmin();
  const [{ data: plan }, { data: trainer }] = await Promise.all([
    admin.from("subscription_plans").select("id").eq("id", parsed.planId).maybeSingle(),
    admin.from("trainers").select("id").eq("user_id", parsed.payerUserId).maybeSingle(),
  ]);
  if (!plan || !trainer) return null;
  const now = new Date().toISOString();
  const { data, error } = await admin.from("trainer_subscriptions").insert({
    trainer_id: trainer.id,
    payer_user_id: parsed.payerUserId,
    payer_type: "trainer",
    plan_id: parsed.planId,
    starts_at: now,
    ends_at: now,
    is_active: false,
    source: "mp",
    status: "pending",
    mp_env: mpEnv(),
    mp_preapproval_id: preapprovalId,
    external_reference: ref,
  }).select("*").maybeSingle();
  if (error) {
    // Lost a race with another delivery: read the winner.
    return await findRow(preapprovalId, ref);
  }
  return data;
}

export async function syncPreapproval(
  preapprovalId: string,
  opts: { failedCharge?: boolean; approvedPaymentAt?: string | null } = {},
): Promise<SyncResult> {
  if (!isMpId(preapprovalId)) return { result: "not_found" };
  let pa: Row;
  try {
    pa = await mp<Row>("GET", `/preapproval/${mpId(preapprovalId)}`);
  } catch (e) {
    if (e instanceof MpError && (e.status === 404 || e.status === 400)) return { result: "not_found" };
    throw e;
  }

  const ref = typeof pa.external_reference === "string" ? pa.external_reference : null;
  let row = await findRow(preapprovalId, ref);
  if (!row && ref && ref.startsWith(CHECKOUT_PREFIX)) {
    const claimed = await claimCheckout(preapprovalId, ref.slice(CHECKOUT_PREFIX.length), pa, opts.approvedPaymentAt ?? null);
    if (typeof claimed === "string") return { result: claimed };
    row = claimed;
  } else if (!row && isMpId(pa.preapproval_plan_id)) {
    const claimed = await claimPlanLink(preapprovalId, pa, opts.approvedPaymentAt ?? null);
    if (typeof claimed === "string") return { result: claimed };
    row = claimed;
  } else if (!row && ref) row = await adoptRow(preapprovalId, ref);
  if (!row) return { result: "unmatched" };
  if (row.source === "manual") return { result: "skipped_manual" };
  if (row.mp_env && row.mp_env !== mpEnv()) return { result: "env_mismatch" };

  const existing: ExistingSub = {
    status: row.status,
    ends_at: row.ends_at ?? null,
    grace_until: row.grace_until ?? null,
    canceled_at: row.canceled_at ?? null,
    last_payment_at: row.last_payment_at ?? null,
  };

  // Payment evidence (first activation must never rest on mp status alone):
  // approved charge from the caller, the preapproval summary, a stored approved
  // mp_payments row, or - last resort - MP's own list of charges.
  const summarized = (pa.summarized ?? {}) as Row;
  const lastCharged = typeof summarized.last_charged_date === "string" ? summarized.last_charged_date : null;
  let evidencePaidAt: string | null = opts.approvedPaymentAt ?? lastCharged;
  let hasEvidence = !!evidencePaidAt || Number(summarized.charged_quantity) > 0;
  let chargesSynced = false;
  if (!hasEvidence && !row.last_payment_at && String(pa.status) !== "pending") {
    const { data: paid, error: paidErr } = await getAdmin().from("mp_payments")
      .select("paid_at").eq("mp_preapproval_id", preapprovalId).eq("status", "approved")
      .order("paid_at", { ascending: false, nullsFirst: false }).limit(1);
    if (paidErr) throw new Error("db_select_failed");
    if (paid?.length) {
      hasEvidence = true;
      evidencePaidAt = paid[0].paid_at ?? null;
    } else {
      try {
        const found = await syncChargesForPreapproval(preapprovalId, row.id);
        chargesSynced = true;
        if (found.approved) {
          hasEvidence = true;
          evidencePaidAt = found.paidAt;
        }
      } catch (e) {
        console.error("sync_charges_failed", e instanceof MpError ? `mp_${e.status}` : (e as Error).message || "error");
      }
    }
  }

  const state = computeSubscriptionState({
    mpStatus: String(pa.status ?? ""),
    nextPaymentDate: typeof pa.next_payment_date === "string" ? pa.next_payment_date : null,
    existing,
    failedCharge: !!opts.failedCharge,
    paymentEvidence: hasEvidence,
    now: new Date(),
    graceDays: graceDays(),
  });
  if (!state) return { result: "unknown_status" };

  const patch: Row = {
    ...state,
    mp_status: String(pa.status),
    mp_env: mpEnv(),
    mp_preapproval_id: preapprovalId,
    next_payment_date: typeof pa.next_payment_date === "string" ? pa.next_payment_date : null,
  };
  const paidAt = opts.approvedPaymentAt ?? evidencePaidAt;
  if (paidAt) patch.last_payment_at = paidAt;
  // Never blank out / overwrite payer_email (MP returns "" on fetch).
  const backfill = payerEmailToBackfill(row.payer_email, pa.payer_email);
  if (backfill) patch.payer_email = backfill;

  // Defense in depth: charged amount must match our plan price.
  if (state.status === "authorized") {
    const { data: plan } = await getAdmin().from("subscription_plans").select("price").eq("id", row.plan_id).maybeSingle();
    const amt = Number((pa.auto_recurring as Row | undefined)?.transaction_amount);
    if (plan && Number.isFinite(amt) && Number(plan.price) !== amt) {
      console.warn("amount_mismatch", { subscription: row.id });
    }
  }

  // .neq guards against an admin flipping the row to manual mid-flight.
  const { error } = await getAdmin().from("trainer_subscriptions")
    .update(patch).eq("id", row.id).neq("source", "manual");
  if (error) throw new Error("db_update_failed");
  // Charge history is best-effort: it must never fail or undo the sync above.
  if (!chargesSynced) {
    try {
      await syncChargesForPreapproval(preapprovalId, row.id);
    } catch (e) {
      console.error("sync_charges_failed", e instanceof MpError ? `mp_${e.status}` : (e as Error).message || "error");
    }
  }

  // First real activation (paid, previously not paid): retire the payer's other
  // live MP subscriptions so an upgrade never double-bills. Best effort; never
  // undoes the sync above.
  if (state.status === "authorized" && hasEvidence && !row.last_payment_at) {
    try {
      await cancelSupersededSubscriptions(row);
    } catch (e) {
      console.error("supersede_failed", e instanceof MpError ? `mp_${e.status}` : (e as Error).message || "error");
    }
  }
  return { result: "synced", subscriptionId: row.id, status: state.status };
}

const MAX_CHARGES = 50;
const MAX_SUPERSEDED = 5;

/**
 * Cancel the same payer's OTHER live source='mp' subscriptions (upgrade /
 * plan switch). Only rows created BEFORE `row` are retired, so two concurrent
 * first activations can never cancel each other. Cancelling on MP keeps access
 * until the paid-through date (syncPreapproval mirrors it as cancelled + ends_at),
 * exactly like mp-manage. Idempotent: once cancelled they no longer match.
 */
async function cancelSupersededSubscriptions(row: Row): Promise<void> {
  if (!row.payer_user_id || !row.created_at) return;
  const { data: others, error } = await getAdmin().from("trainer_subscriptions")
    .select("id, mp_preapproval_id")
    .eq("payer_user_id", row.payer_user_id).eq("source", "mp").eq("mp_env", mpEnv())
    .neq("id", row.id).not("mp_preapproval_id", "is", null)
    .in("status", ["authorized", "pending", "paused", "past_due"])
    .lt("created_at", row.created_at)
    .order("created_at", { ascending: true }).limit(MAX_SUPERSEDED);
  if (error) throw new Error("db_select_failed");
  for (const o of others ?? []) {
    const oid = String(o.mp_preapproval_id);
    if (oid === row.mp_preapproval_id || !isMpId(oid)) continue;
    try {
      await mp("PUT", `/preapproval/${mpId(oid)}`, { status: "cancelled" });
    } catch (e) {
      // 404/400 = already gone or not cancellable: still re-sync to mirror MP.
      console.error("supersede_cancel_failed", e instanceof MpError ? `mp_${e.status}` : "error");
    }
    try {
      await syncPreapproval(oid);
    } catch (e) {
      console.error("supersede_sync_failed", e instanceof MpError ? `mp_${e.status}` : (e as Error).message || "error");
    }
  }
}

/** Upsert the charges MP lists for OUR preapproval into mp_payments (idempotent).
 *  Returns whether an approved charge was seen (and its date). */
async function syncChargesForPreapproval(
  preapprovalId: string,
  subscriptionId: string,
): Promise<{ approved: boolean; paidAt: string | null }> {
  const found = { approved: false, paidAt: null as string | null };
  if (!isMpId(preapprovalId)) return found;
  const res = await mp<Row>(
    "GET",
    `/authorized_payments/search?preapproval_id=${mpId(preapprovalId)}`,
  );
  const results = Array.isArray(res?.results) ? (res.results as Row[]).slice(0, MAX_CHARGES) : [];
  let failed = 0;
  for (const ap of results) {
    // Defense in depth: only charges that belong to this preapproval.
    if (ap.preapproval_id != null && String(ap.preapproval_id) !== preapprovalId) continue;
    const rec = authorizedPaymentToRecord(ap as Parameters<typeof authorizedPaymentToRecord>[0]);
    if (!rec) continue;
    if (rec.outcome === "approved") {
      found.approved = true;
      if (rec.paidAt && (!found.paidAt || Date.parse(rec.paidAt) > Date.parse(found.paidAt))) found.paidAt = rec.paidAt;
    }
    try {
      await recordPayment({ id: subscriptionId }, {
        mpPaymentId: rec.mpPaymentId,
        preapprovalId,
        status: rec.status,
        statusDetail: rec.statusDetail,
        amount: rec.amount,
        currency: rec.currency,
        paidAt: rec.paidAt,
        raw: ap,
      });
    } catch {
      failed++;
    }
  }
  if (failed) console.error("sync_charges_partial", { failed });
  return found;
}

// Trimmed copy of a payment object: ids, status and amounts only.
function trimRaw(o: Row): Row {
  const keys = ["id", "status", "status_detail", "transaction_amount", "currency_id", "preapproval_id",
    "retry_attempt", "debit_date", "date_created", "last_modified", "date_approved", "reason"];
  const out: Row = {};
  for (const k of keys) if (o[k] !== undefined) out[k] = o[k];
  return out;
}

async function recordPayment(sub: { id: string }, p: {
  mpPaymentId: string;
  preapprovalId: string;
  status: string;
  statusDetail: string | null;
  amount: number | null;
  currency: string | null;
  paidAt: string | null;
  raw: Row;
}): Promise<void> {
  const admin = getAdmin();
  const { data: row } = await admin.from("trainer_subscriptions")
    .select("id, source, trainer_id, payer_user_id").eq("id", sub.id).maybeSingle();
  if (!row || row.source === "manual") return;
  const { error } = await admin.from("mp_payments").upsert({
    subscription_id: row.id,
    payer_user_id: row.payer_user_id,
    trainer_id: row.trainer_id,
    mp_preapproval_id: p.preapprovalId,
    mp_payment_id: p.mpPaymentId,
    mp_env: mpEnv(),
    amount: p.amount,
    currency_id: p.currency ?? "ARS",
    status: p.status,
    status_detail: p.statusDetail,
    paid_at: p.paidAt,
    raw: trimRaw(p.raw),
  }, { onConflict: "mp_payment_id" });
  if (error) throw new Error("db_payment_upsert_failed");
}

/** Topic subscription_authorized_payment. */
export async function syncAuthorizedPayment(id: string): Promise<SyncResult> {
  if (!isMpId(id)) return { result: "not_found" };
  let ap: Row;
  try {
    ap = await mp<Row>("GET", `/authorized_payments/${mpId(id)}`);
  } catch (e) {
    if (e instanceof MpError && (e.status === 404 || e.status === 400)) return { result: "not_found" };
    throw e;
  }
  const preapprovalId = ap.preapproval_id != null ? String(ap.preapproval_id) : "";
  if (!isMpId(preapprovalId)) return { result: "unmatched" };

  const outcome = mapAuthorizedPayment(ap as Parameters<typeof mapAuthorizedPayment>[0]);
  const paidAt = outcome === "approved"
    ? String(ap.debit_date ?? ap.last_modified ?? new Date().toISOString())
    : null;
  const res = await syncPreapproval(preapprovalId, {
    failedCharge: outcome === "failed",
    approvedPaymentAt: paidAt,
  });
  if (res.result !== "synced") return res;

  const pay = (ap.payment ?? {}) as Row;
  const mpPaymentId = pay.id != null ? String(pay.id) : `ap-${id}`;
  const status = outcome === "approved"
    ? "approved"
    : outcome === "failed"
    ? (mapPaymentStatus(pay.status) === "unknown" ? "rejected" : mapPaymentStatus(pay.status))
    : outcome === "scheduled"
    ? "pending"
    : mapPaymentStatus(pay.status);
  if (outcome !== "scheduled") {
    const amt = Number(ap.transaction_amount);
    await recordPayment({ id: res.subscriptionId }, {
      mpPaymentId,
      preapprovalId,
      status,
      statusDetail: typeof pay.status_detail === "string" ? pay.status_detail : null,
      amount: Number.isFinite(amt) ? amt : null,
      currency: typeof ap.currency_id === "string" ? ap.currency_id : null,
      paidAt,
      raw: ap,
    });
  }
  return res;
}

/** Topic payment (secondary). Only acts when the payment is linkable to a preapproval. */
export async function syncPayment(id: string): Promise<SyncResult> {
  if (!isMpId(id)) return { result: "not_found" };
  let pay: Row;
  try {
    pay = await mp<Row>("GET", `/v1/payments/${mpId(id)}`);
  } catch (e) {
    if (e instanceof MpError && (e.status === 404 || e.status === 400)) return { result: "not_found" };
    throw e;
  }
  let preapprovalId = (pay.metadata as Row | undefined)?.preapproval_id;
  preapprovalId = preapprovalId != null ? String(preapprovalId) : "";
  if (!isMpId(preapprovalId)) {
    const ref = typeof pay.external_reference === "string" ? pay.external_reference : null;
    if (!ref) return { result: "unmatched" };
    const { data } = await getAdmin().from("trainer_subscriptions")
      .select("mp_preapproval_id").eq("external_reference", ref).maybeSingle();
    preapprovalId = data?.mp_preapproval_id ?? "";
    if (!isMpId(preapprovalId)) return { result: "unmatched" };
  }
  const status = mapPaymentStatus(pay.status as string);
  const paidAt = status === "approved" ? String(pay.date_approved ?? new Date().toISOString()) : null;
  const res = await syncPreapproval(preapprovalId, {
    failedCharge: status === "rejected",
    approvedPaymentAt: paidAt,
  });
  if (res.result !== "synced") return res;
  const amt = Number(pay.transaction_amount);
  await recordPayment({ id: res.subscriptionId }, {
    mpPaymentId: String(pay.id ?? id),
    preapprovalId,
    status,
    statusDetail: typeof pay.status_detail === "string" ? pay.status_detail : null,
    amount: Number.isFinite(amt) ? amt : null,
    currency: typeof pay.currency_id === "string" ? pay.currency_id : null,
    paidAt,
    raw: pay,
  });
  return res;
}

// ---------------------------------------------------------------------------
// Landing pay-first checkout (mp-checkout). The visitor has no account yet, so
// the preapproval carries external_reference "checkout:<mp_checkouts.id>".
// The account is created ONLY once MP confirms a payment: then we provision
// the trainer, email the first-login link and create the trainer_subscriptions
// row, after which the normal sync above takes over (renewals included).
// ---------------------------------------------------------------------------
export const CHECKOUT_PREFIX = "checkout:";
const CLAIM_LOCK_MS = 10 * 60_000;

async function hasApprovedCharge(preapprovalId: string, pa: Row, approvedPaymentAt: string | null): Promise<boolean> {
  if (approvedPaymentAt) return true;
  const summarized = (pa.summarized ?? {}) as Row;
  if (typeof summarized.last_charged_date === "string" || Number(summarized.charged_quantity) > 0) return true;
  const res = await mp<Row>("GET", `/authorized_payments/search?preapproval_id=${mpId(preapprovalId)}`);
  const results = Array.isArray(res?.results) ? (res.results as Row[]).slice(0, MAX_CHARGES) : [];
  return results.some((ap) =>
    (ap.preapproval_id == null || String(ap.preapproval_id) === preapprovalId) &&
    authorizedPaymentToRecord(ap as Parameters<typeof authorizedPaymentToRecord>[0])?.outcome === "approved"
  );
}

type ClaimOutcome = Row | null | "checkout_unpaid" | "checkout_review" | "checkout_needs_email";

/**
 * Subscription started from the landing plan link (MP preapproval_plan): no
 * form, so we only know the plan. One mp_checkouts row per preapproval holds
 * the email (from the MP payment, or typed on the return page) until claimed.
 */
async function claimPlanLink(preapprovalId: string, pa: Row, approvedPaymentAt: string | null): Promise<ClaimOutcome> {
  const admin = getAdmin();
  const { data: plan, error } = await admin.from("subscription_plans").select("id, audience")
    .eq("mp_plan_id", String(pa.preapproval_plan_id)).eq("mp_env", mpEnv()).maybeSingle();
  if (error) throw new Error("db_select_failed");
  if (!plan || plan.audience !== "trainer") return null;
  const co = await ensurePlanLinkCheckout(preapprovalId, plan.id);
  if (!co) return null;
  return await claimCheckout(preapprovalId, co.id, pa, approvedPaymentAt, true);
}

/** Get-or-create the mp_checkouts row of a plan-link preapproval (race-safe on the unique id). */
export async function ensurePlanLinkCheckout(preapprovalId: string, planId: string): Promise<Row | null> {
  const admin = getAdmin();
  const { error } = await admin.from("mp_checkouts").upsert(
    { plan_id: planId, mp_env: mpEnv(), mp_preapproval_id: preapprovalId },
    { onConflict: "mp_preapproval_id", ignoreDuplicates: true },
  );
  if (error) throw new Error("db_upsert_failed");
  const { data, error: selErr } = await admin.from("mp_checkouts").select("*")
    .eq("mp_preapproval_id", preapprovalId).maybeSingle();
  if (selErr) throw new Error("db_select_failed");
  return data;
}

const fullName = (first: unknown, last: unknown) =>
  [first, last].filter((v) => typeof v === "string" && v.trim()).map((v) => (v as string).trim()).join(" ")
    .replace(/\s+/g, " ").slice(0, 120);

/**
 * Payer email + name as MP reports them: the preapproval first (often ""), then
 * the payer of an approved charge (GET /v1/payments with our token).
 */
async function payerFromMp(preapprovalId: string, pa: Row): Promise<{ email: string | null; name: string }> {
  let name = fullName(pa.payer_first_name, pa.payer_last_name);
  const direct = typeof pa.payer_email === "string" ? pa.payer_email.trim().toLowerCase() : "";
  if (isEmail(direct)) return { email: direct, name };
  const res = await mp<Row>("GET", `/authorized_payments/search?preapproval_id=${mpId(preapprovalId)}`);
  const results = Array.isArray(res?.results) ? (res.results as Row[]).slice(0, 5) : [];
  for (const ap of results) {
    if (ap.preapproval_id != null && String(ap.preapproval_id) !== preapprovalId) continue;
    const payId = ap.payment?.id != null ? String(ap.payment.id) : "";
    if (!isMpId(payId)) continue;
    let pay: Row;
    try {
      pay = await mp<Row>("GET", `/v1/payments/${mpId(payId)}`);
    } catch (e) {
      if (e instanceof MpError && (e.status === 404 || e.status === 400)) continue;
      throw e;
    }
    const payer = (pay.payer ?? {}) as Row;
    name ||= fullName(payer.first_name, payer.last_name);
    const email = typeof payer.email === "string" ? payer.email.trim().toLowerCase() : "";
    if (isEmail(email)) return { email, name };
  }
  console.warn("checkout_payer_email_missing", { preapproval: preapprovalId });
  return { email: null, name };
}

async function claimCheckout(
  preapprovalId: string,
  checkoutId: string,
  pa: Row,
  approvedPaymentAt: string | null,
  planLink = false,
): Promise<ClaimOutcome> {
  if (!isUuid(checkoutId)) return null;
  const admin = getAdmin();
  const { data: found, error } = await admin.from("mp_checkouts").select("*").eq("id", checkoutId).maybeSingle();
  if (error) throw new Error("db_select_failed");
  let co = found;
  if (!co || co.mp_env !== mpEnv()) return null;
  if (co.mp_preapproval_id && co.mp_preapproval_id !== preapprovalId) return null;
  if (co.status === "claimed") return await findRow(preapprovalId, CHECKOUT_PREFIX + checkoutId);
  if (co.status === "needs_review") return "checkout_review";
  if (co.status !== "pending" && co.status !== "claiming") return null;
  if (String(pa.status) !== "authorized" || !(await hasApprovedCharge(preapprovalId, pa, approvedPaymentAt))) {
    return "checkout_unpaid";
  }

  // Plan-link checkout (no form): the payer's MP email is authoritative. An
  // email typed on the return page is only the fallback when MP gives none, so
  // a leaked preapproval id can never redirect the account of a payer MP knows.
  if (planLink) {
    const payer = await payerFromMp(preapprovalId, pa);
    if (!payer.email && !co.email) return "checkout_needs_email";
    if (payer.email && payer.email !== co.email) {
      const { data: filled, error: fillErr } = await admin.from("mp_checkouts")
        .update({ email: payer.email, name: co.name || payer.name || null })
        .eq("id", co.id).in("status", ["pending", "claiming"]).select("*");
      if (fillErr) throw new Error("db_update_failed");
      if (!filled?.length) throw new Error("checkout_busy"); // transient: retried
      co = filled[0];
    } else if (!co.name && payer.name) co = { ...co, name: payer.name };
  }
  const coName: string = (co.name && String(co.name).trim()) || String(co.email).split("@")[0].slice(0, 120);

  // Lock (pending -> claiming). A stale lock from a crashed attempt may be taken over.
  const staleIso = new Date(Date.now() - CLAIM_LOCK_MS).toISOString();
  const { data: locked } = await admin.from("mp_checkouts")
    .update({ status: "claiming", mp_preapproval_id: preapprovalId })
    .eq("id", co.id)
    .or(`status.eq.pending,and(status.eq.claiming,updated_at.lt."${staleIso}")`)
    .select("id");
  if (!locked?.length) throw new Error("checkout_busy"); // transient: MP retries

  const release = (status: "pending" | "needs_review") =>
    admin.from("mp_checkouts").update({ status }).eq("id", co.id).eq("status", "claiming");

  try {
    const { data: plan } = await admin.from("subscription_plans").select("id, name").eq("id", co.plan_id).maybeSingle();
    if (!plan) throw new Error("checkout_plan_missing");

    // Never attach a payment to an existing account by email: an admin reviews it.
    const { data: existing } = await admin.from("profiles").select("id").eq("email", co.email).maybeSingle();
    if (existing) {
      await release("needs_review");
      console.warn("checkout_needs_review", { checkout: co.id });
      return "checkout_review";
    }

    let trainerId = "";
    let userId: string;
    try {
      ({ userId } = await provisionUser(admin, co.email, coName, "trainer", async (uid) => {
        const { data, error } = await admin.from("trainers").insert({ user_id: uid, name: coName }).select("id").single();
        if (error) throw error;
        trainerId = data.id;
      }));
    } catch (e) {
      // Auth user with that email already exists (different case / no profile).
      if ((e as { code?: string })?.code === "email_exists") {
        await release("needs_review");
        console.warn("checkout_needs_review", { checkout: co.id });
        return "checkout_review";
      }
      throw e;
    }

    const nowIso = new Date().toISOString();
    const { data: sub, error: subErr } = await admin.from("trainer_subscriptions").insert({
      trainer_id: trainerId,
      payer_user_id: userId,
      payer_type: "trainer",
      plan_id: plan.id,
      starts_at: nowIso,
      ends_at: nowIso,
      is_active: false,
      source: "mp",
      status: "pending",
      mp_status: String(pa.status),
      mp_env: mpEnv(),
      mp_preapproval_id: preapprovalId,
      external_reference: CHECKOUT_PREFIX + checkoutId,
      payer_email: co.email,
    }).select("*").single();
    if (subErr || !sub) throw new Error("checkout_sub_insert_failed");

    // The account and plan exist now; a failed email must not undo them (the
    // admin can resend the invitation from the panel).
    let sent = false;
    try {
      sent = (await issueInvite(admin, userId, co.email, coName, { kind: "paid_trainer", plan: plan.name })).sent;
    } catch {
      console.error("checkout_invite_failed", { checkout: co.id });
    }
    await admin.from("mp_checkouts").update({
      status: "claimed",
      claimed_user_id: userId,
      claimed_at: nowIso,
      invite_sent: sent,
    }).eq("id", co.id);
    return sub;
  } catch (e) {
    await release("pending");
    throw e;
  }
}

/** Create the hosted-checkout preapproval (Option A). Throws MpError on MP failure. */
export async function createPreapproval(b: {
  reason: string;
  externalReference: string;
  payerEmail: string;
  backUrl: string;
  plan: Row;
}): Promise<{ preapprovalId: string; initPoint: string | null }> {
  const prefix = mpEnv() === "test" ? "[TEST] " : "";
  const created = await mp<Row>("POST", "/preapproval", {
    reason: `${prefix}${b.reason}`.slice(0, 200),
    external_reference: b.externalReference,
    payer_email: b.payerEmail,
    back_url: b.backUrl,
    status: "pending",
    auto_recurring: {
      frequency: Number(b.plan.frequency ?? 1),
      frequency_type: String(b.plan.frequency_type ?? "months"),
      transaction_amount: Number(b.plan.price),
      currency_id: String(b.plan.currency_id ?? "ARS"),
    },
  }, b.externalReference);
  if (!created.id) throw new HttpError(502, "Respuesta invalida de Mercado Pago");
  return { preapprovalId: String(created.id), initPoint: safeInitPoint(created.init_point) };
}
