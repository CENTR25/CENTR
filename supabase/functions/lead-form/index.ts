// Public trainer lead form (prgs.app/s/<slug>), replaces the Google Form in a
// coach's Instagram bio.
//   { action: "get", slug }                         -> { form }
//   { action: "submit", slug, responses, website? } -> { ok: true }
// anon never reads lead_forms / writes leads directly: everything goes through
// here with the service role. `website` is a honeypot. Rate-limited per hashed
// IP and per form. A new lead notifies the trainer in-app and by email.
import { getAdmin, HttpError, json, readJson, requireEnv, serveJson } from "../_shared/http.ts";
import { hmacSha256Hex } from "../_shared/logic.ts";
import { sendViaResend } from "../_shared/invite.ts";
import { cleanResponses, contactOf, type LeadField, publicFields, SLUG_RE } from "../_shared/lead.ts";

const PER_IP_PER_HOUR = 5;
const PER_FORM_PER_DAY = 200;
const APP_URL = Deno.env.get("APP_BASE_URL") ?? "https://prgs.app";
// White "prgs" wordmark (PNG: Gmail/Outlook do not render SVG), served by the
// web build from assets/images/prgs_logo.png.
const LOGO_URL = `${APP_URL}/assets/assets/images/prgs_logo.png`;

const esc = (v: string) =>
  v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");

async function loadForm(slug: string) {
  if (!SLUG_RE.test(slug)) throw new HttpError(404, "Formulario no disponible");
  const admin = getAdmin();
  const { data, error } = await admin.from("lead_forms")
    .select("id, trainer_id, title, description, fields, is_active, trainers(name, profile_photo, user_id)")
    .eq("slug", slug).maybeSingle();
  if (error) throw new HttpError(503, "Error temporal, probá de nuevo");
  if (!data || !data.is_active) throw new HttpError(404, "Formulario no disponible");
  return data as unknown as {
    id: string;
    trainer_id: string;
    title: string;
    description: string | null;
    fields: unknown;
    trainers: { name: string | null; profile_photo: string | null; user_id: string } | null;
  };
}

function leadEmailHtml(trainerName: string, fields: LeadField[], r: Record<string, string | string[]>) {
  const rows = fields.filter((f) => r[f.key] != null).map((f) => {
    const v = r[f.key];
    const val = Array.isArray(v) ? v.join(", ") : v;
    return `<p style="margin:0 0 4px;color:#64748B;font-size:12px">${esc(f.label)}</p>
<p style="margin:0 0 14px;color:#0B1F3A;font-size:15px">${esc(val)}</p>`;
  }).join("");
  return `<!doctype html><html lang="es"><body style="margin:0;padding:24px;background:#F3F6FA;font-family:Arial,Helvetica,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center">
<table role="presentation" width="480" cellpadding="0" cellspacing="0" style="max-width:480px;background:#ffffff;border-radius:20px;overflow:hidden">
<tr><td style="background:#0B1F3A;padding:22px 28px"><img src="${LOGO_URL}" width="92" height="48" alt="PRGS" style="display:block;border:0;outline:none;text-decoration:none;height:48px;width:92px"></td></tr>
<tr><td style="padding:28px">
<h1 style="margin:0 0 8px;font-size:22px;color:#0B1F3A">¡Nueva solicitud, ${esc(trainerName)}!</h1>
<p style="margin:0 0 20px;color:#475569;font-size:15px;line-height:1.5">Alguien completó tu formulario y quiere empezar a entrenar con vos.</p>
${rows}
<p style="margin:10px 0 0"><a href="${esc(APP_URL)}" style="display:inline-block;background:#2DD4BF;color:#0B1F3A;text-decoration:none;font-weight:700;padding:14px 28px;border-radius:14px;font-size:15px">Ver en PRGS</a></p>
</td></tr></table>
<p style="color:#94A3B8;font-size:12px;margin:16px 0 0">PRGS · prgs.app</p>
</td></tr></table></body></html>`;
}

serveJson(async (req) => {
  const body = await readJson(req, 16384);
  const slug = typeof body.slug === "string" ? body.slug.trim().toLowerCase() : "";

  if (body.action === "get") {
    const form = await loadForm(slug);
    return json(req, {
      form: {
        title: form.title,
        description: form.description,
        fields: publicFields(form.fields),
        trainer: { name: form.trainers?.name ?? null, photo: form.trainers?.profile_photo ?? null },
      },
    });
  }

  if (body.action !== "submit") throw new HttpError(400, "Acción inválida");

  // Honeypot: pretend success, store nothing.
  if (typeof body.website === "string" && body.website.trim() !== "") return json(req, { ok: true });

  const form = await loadForm(slug);
  const fields = publicFields(form.fields);
  const cleaned = cleanResponses(fields, body.responses);
  if (!cleaned.ok) throw new HttpError(400, cleaned.error);

  const admin = getAdmin();

  // ---- rate limit (hashed IP, never the raw address) ----
  const ip = req.headers.get("cf-connecting-ip") ??
    req.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "unknown";
  const ipHash = await hmacSha256Hex(requireEnv("SUPABASE_SERVICE_ROLE_KEY"), `lead-form:${ip}`);
  const hourAgo = new Date(Date.now() - 3600_000).toISOString();
  const dayAgo = new Date(Date.now() - 86_400_000).toISOString();
  const [{ count: mine, error: e1 }, { count: perForm, error: e2 }] = await Promise.all([
    admin.from("lead_submit_attempts").select("id", { count: "exact", head: true })
      .eq("ip_hash", ipHash).gte("created_at", hourAgo),
    admin.from("lead_submit_attempts").select("id", { count: "exact", head: true })
      .eq("form_id", form.id).gte("created_at", dayAgo),
  ]);
  if (e1 || e2) throw new HttpError(503, "Error temporal, probá de nuevo");
  if ((mine ?? 0) >= PER_IP_PER_HOUR || (perForm ?? 0) >= PER_FORM_PER_DAY) {
    throw new HttpError(429, "Demasiados envíos. Probá de nuevo en un rato.");
  }
  await admin.from("lead_submit_attempts").insert({ ip_hash: ipHash, form_id: form.id });

  const contact = contactOf(cleaned.responses);
  const { data: lead, error: insErr } = await admin.from("leads").insert({
    trainer_id: form.trainer_id,
    form_id: form.id,
    responses: cleaned.responses,
    ...contact,
  }).select("id").single();
  if (insErr || !lead) throw new HttpError(503, "No pudimos enviar tu solicitud, probá de nuevo");

  // ---- notify the trainer (best effort: the lead is already saved) ----
  const who = contact.name ?? "Alguien";
  const userId = form.trainers?.user_id;
  if (userId) {
    const { error: nErr } = await admin.from("notifications").insert({
      user_id: userId,
      type: "new_lead",
      title: "Nueva solicitud",
      message: `${who} completó tu formulario de solicitud.`,
      data: { lead_id: lead.id },
    });
    if (nErr) console.error("lead-form: notification insert failed", nErr.code);

    const { data: prof } = await admin.from("profiles").select("email").eq("id", userId).maybeSingle();
    const to = prof?.email as string | undefined;
    if (to) {
      const trainerName = form.trainers?.name ?? "";
      const text = `Nueva solicitud de ${who} en tu formulario de PRGS.\n` +
        fields.filter((f) => cleaned.responses[f.key] != null).map((f) => {
          const v = cleaned.responses[f.key];
          return `${f.label}: ${Array.isArray(v) ? v.join(", ") : v}`;
        }).join("\n") + `\n\nVer en PRGS: ${APP_URL}`;
      const r = await sendViaResend(
        to,
        `Nueva solicitud en PRGS: ${who}`,
        leadEmailHtml(trainerName, fields, cleaned.responses),
        text,
      );
      if (!r.sent) console.error("lead-form: email not sent", r.reason);
    }
  }

  return json(req, { ok: true });
});
