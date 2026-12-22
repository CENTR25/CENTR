// Account provisioning + first-login invitation email (Resend), shared by
// admin-auth and the landing checkout (billing.ts). Callers pass their
// service-role client.
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
export const FIRST_LOGIN_BASE_URL = Deno.env.get("FIRST_LOGIN_BASE_URL") ??
  "https://prgs.app/first-login";

// White "prgs" wordmark for email headers (PNG: Gmail/Outlook don't render
// SVG), served by the web build from assets/images/prgs_logo.png.
export const EMAIL_LOGO_URL = "https://prgs.app/assets/assets/images/prgs_logo.png";

const esc = (v: string) =>
  v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");

// "como entrenador" / "como profe de sala de X" / "como gimnasio".
export type InviteRole = { kind: "trainer" } | { kind: "paid_trainer"; plan: string } | { kind: "free_trainer" } | {
  kind: "gym_trainer";
  gym: string;
} | {
  kind: "gym";
};
const roleLine = (r: InviteRole) =>
  r.kind === "paid_trainer"
    ? `como entrenador. Tu pago del ${r.plan} fue confirmado`
    : r.kind === "free_trainer"
    ? "como entrenador. Tu cuenta gratis ya está lista"
    : r.kind === "gym"
    ? "como gimnasio"
    : r.kind === "gym_trainer"
    ? `como profe de sala de ${r.gym}`
    : "como entrenador";

export function invitationHtml(
  name: string,
  link: string,
  tempPassword?: string,
  role: InviteRole = { kind: "trainer" },
): string {
  const pwd = tempPassword
    ? `<p style="margin:0 0 8px;color:#475569;font-size:14px">Tu contraseña temporal:</p>
       <p style="margin:0 0 20px;padding:12px 14px;background:#EEF2F7;border-radius:12px;font-family:monospace;font-size:15px;color:#0B1F3A">${
      esc(tempPassword)
    }</p>`
    : "";
  return `<!doctype html><html lang="es"><body style="margin:0;padding:24px;background:#F3F6FA;font-family:Arial,Helvetica,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center">
<table role="presentation" width="480" cellpadding="0" cellspacing="0" style="max-width:480px;background:#ffffff;border-radius:20px;overflow:hidden">
<tr><td style="background:#0B1F3A;padding:22px 28px"><img src="${EMAIL_LOGO_URL}" width="92" height="48" alt="PRGS" style="display:block;border:0;outline:none;text-decoration:none;height:48px;width:92px"></td></tr>
<tr><td style="padding:28px">
<h1 style="margin:0 0 12px;font-size:22px;color:#0B1F3A">¡Hola ${esc(name)}!</h1>
<p style="margin:0 0 20px;color:#475569;font-size:15px;line-height:1.5">Te invitamos a PRGS ${esc(roleLine(role))}. Activá tu cuenta y elegí tu contraseña desde el siguiente botón.</p>
${pwd}
<p style="margin:0 0 24px"><a href="${
    esc(link)
  }" style="display:inline-block;background:#2DD4BF;color:#0B1F3A;text-decoration:none;font-weight:700;padding:14px 28px;border-radius:14px;font-size:15px">Activar mi cuenta</a></p>
<p style="margin:0;color:#94A3B8;font-size:12px;line-height:1.5">El enlace vence en 7 días. Si el botón no funciona, copiá y pegá esta dirección en tu navegador:<br>${
    esc(link)
  }</p>
</td></tr></table>
<p style="color:#94A3B8;font-size:12px;margin:16px 0 0">PRGS · prgs.app</p>
</td></tr></table></body></html>`;
}

type SendResult = { sent: true } | {
  sent: false;
  reason: "not_configured" | "provider_error";
};

export async function sendViaResend(
  to: string,
  subject: string,
  html: string,
  text: string,
): Promise<SendResult> {
  const apiKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("INVITE_FROM_EMAIL");
  if (!apiKey || !from) return { sent: false, reason: "not_configured" };
  try {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ from, to: [to], subject, html, text }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) {
      // Status only: the response/request may contain the recipient or link.
      console.error("send_invitation: resend responded", res.status);
      return { sent: false, reason: "provider_error" };
    }
    return { sent: true };
  } catch {
    console.error("send_invitation: resend request failed");
    return { sent: false, reason: "provider_error" };
  }
}

export function inviteText(name: string, link: string, role: InviteRole, tempPassword?: string) {
  return `Hola ${name}, te invitamos a PRGS ${roleLine(role)}.\n` +
    (tempPassword ? `Contraseña temporal: ${tempPassword}\n` : "") +
    `Activá tu cuenta acá: ${link}\nEl enlace vence en 7 días.`;
}

const tempPasswordNew = () =>
  crypto.randomUUID().replace(/-/g, "").slice(0, 12) + "A1!";

// 32 hex chars from a CSPRNG: the token is the sole first-login credential.
const newToken = () => {
  const b = new Uint8Array(16);
  crypto.getRandomValues(b);
  return Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
};

export async function issueInvite(
  admin: SupabaseClient,
  userId: string,
  email: string,
  name: string,
  role: InviteRole,
  tempPassword?: string,
) {
  const token = newToken();
  const { error } = await admin.from("invitation_tokens").insert({
    user_id: userId,
    token,
    expires_at: new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString(),
    is_used: false,
  });
  if (error) throw error;
  const link = `${FIRST_LOGIN_BASE_URL}?token=${encodeURIComponent(token)}`;
  const res = await sendViaResend(
    email,
    "Tu invitación a PRGS",
    invitationHtml(name, link, tempPassword, role),
    inviteText(name, link, role, tempPassword),
  );
  return { link, sent: res.sent };
}

// Create a confirmed auth user + profile, then run [rows] (role tables). Any
// failure after the auth user exists deletes it again (no half accounts).
export async function provisionUser(
  admin: SupabaseClient,
  email: string,
  name: string,
  role: "gym" | "trainer",
  rows: (userId: string) => Promise<void>,
) {
  const tempPassword = tempPasswordNew();
  const { data, error } = await admin.auth.admin.createUser({
    email,
    password: tempPassword,
    email_confirm: true,
    user_metadata: { full_name: name, role },
  });
  if (error) throw error;
  const userId = data.user.id;
  try {
    const { error: pErr } = await admin.from("profiles").insert({
      id: userId,
      email,
      role,
      is_active: true,
    });
    if (pErr) throw pErr;
    await rows(userId);
  } catch (e) {
    await admin.auth.admin.deleteUser(userId);
    throw e;
  }
  return { userId, tempPassword };
}
