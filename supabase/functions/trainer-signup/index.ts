// Public trainer self-signup from the landing ("Probar gratis").
//   { name, email, website? } -> { ok: true }   (same answer whether or not the
//   email already has an account: no account enumeration)
// Creates a confirmed trainer account on the free plan (price 0, trainer
// audience) and emails the first-login activation link. The link is the only
// way in, so it doubles as email-ownership proof. Rate-limited per hashed IP
// and globally; `website` is a honeypot (bots fill it, people never see it).
import { getAdmin, HttpError, json, readJson, requireEnv, serveJson } from "../_shared/http.ts";
import { hmacSha256Hex, isEmail } from "../_shared/logic.ts";
import { issueInvite, provisionUser } from "../_shared/invite.ts";

const PER_IP_PER_HOUR = 3;
const GLOBAL_PER_HOUR = 40;
const FREE_UNTIL = "2099-12-31T23:59:59Z"; // free plan never expires

const ok = (req: Request) => json(req, { ok: true });

serveJson(async (req) => {
  const body = await readJson(req, 2048);
  // Honeypot: pretend success, do nothing.
  if (typeof body.website === "string" && body.website.trim() !== "") return ok(req);

  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  const name = typeof body.name === "string" ? body.name.trim().replace(/\s+/g, " ") : "";
  if (!isEmail(email)) throw new HttpError(400, "Ingresá un email válido");
  if (name.length < 2 || name.length > 80) throw new HttpError(400, "Ingresá tu nombre");

  const admin = getAdmin();

  // ---- rate limit (hashed IP, never the raw address) ----
  const ip = req.headers.get("cf-connecting-ip") ??
    req.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "unknown";
  const ipHash = await hmacSha256Hex(requireEnv("SUPABASE_SERVICE_ROLE_KEY"), `trainer-signup:${ip}`);
  const hourAgo = new Date(Date.now() - 3600_000).toISOString();
  const [{ count: mine, error: e1 }, { count: all, error: e2 }] = await Promise.all([
    admin.from("trainer_signup_attempts").select("id", { count: "exact", head: true })
      .eq("ip_hash", ipHash).gte("created_at", hourAgo),
    admin.from("trainer_signup_attempts").select("id", { count: "exact", head: true })
      .gte("created_at", hourAgo),
  ]);
  if (e1 || e2) throw new HttpError(503, "Error temporal, probá de nuevo");
  if ((mine ?? 0) >= PER_IP_PER_HOUR || (all ?? 0) >= GLOBAL_PER_HOUR) {
    throw new HttpError(429, "Demasiados intentos. Probá de nuevo en un rato.");
  }
  await admin.from("trainer_signup_attempts").insert({ ip_hash: ipHash });

  // ---- existing account: same answer, nothing sent ----
  const { data: existing } = await admin.from("profiles").select("id").eq("email", email).maybeSingle();
  if (existing) return ok(req);

  const { data: plan, error: planErr } = await admin.from("subscription_plans").select("id, name")
    .eq("audience", "trainer").eq("is_active", true).eq("price", 0)
    .order("max_students", { ascending: true }).limit(1).maybeSingle();
  if (planErr || !plan) throw new HttpError(503, "El plan gratis no está disponible");

  let userId: string;
  try {
    ({ userId } = await provisionUser(admin, email, name, "trainer", async (uid) => {
      const { data: trainer, error } = await admin.from("trainers").insert({ user_id: uid, name })
        .select("id").single();
      if (error) throw error;
      const nowIso = new Date().toISOString();
      const { error: subErr } = await admin.from("trainer_subscriptions").insert({
        trainer_id: trainer.id,
        payer_user_id: uid,
        payer_type: "trainer",
        plan_id: plan.id,
        starts_at: nowIso,
        ends_at: FREE_UNTIL,
        is_active: true,
        source: "manual",
        status: "authorized",
      });
      if (subErr) throw subErr;
    }));
  } catch (e) {
    // Auth user exists without a profile (other casing etc.): same answer.
    if ((e as { code?: string })?.code === "email_exists") return ok(req);
    throw e;
  }

  try {
    const { sent } = await issueInvite(admin, userId, email, name, { kind: "free_trainer" });
    if (!sent) console.error("trainer-signup: invite email not sent");
  } catch {
    console.error("trainer-signup: invite failed");
  }
  return ok(req);
});
