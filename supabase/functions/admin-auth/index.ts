// Privileged auth operations that the Flutter client cannot perform with the
// anon key:
//   create_trainer        (admin JWT required)  — creates confirmed auth user
//   delete_user           (admin JWT required)  — deletes a non-admin auth user
//   delete_student        (admin, or the student's own trainer)
//   complete_first_login  (invitation token is the credential, pre-auth)
//   send_invitation       (admin JWT required)  — emails the first-login link via Resend
//   create_gym            (admin JWT required)  — gym account + gyms row + invite, all server-side
//   create_gym_trainer    (gym JWT required)    — profe de sala of the caller's gym + invite
//   resend_invitation     (admin, or the gym that owns the trainer) — fresh token + email
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });


const FIRST_LOGIN_BASE_URL = Deno.env.get("FIRST_LOGIN_BASE_URL") ??
  "https://prgs.app/first-login";

const esc = (v: string) =>
  v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");

// "como entrenador" / "como profe de sala de X" / "como gimnasio".
type InviteRole = { kind: "trainer" } | { kind: "gym_trainer"; gym: string } | {
  kind: "gym";
};
const roleLine = (r: InviteRole) =>
  r.kind === "gym"
    ? "como gimnasio"
    : r.kind === "gym_trainer"
    ? `como profe de sala de ${r.gym}`
    : "como entrenador";

function invitationHtml(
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
<tr><td style="background:#0B1F3A;padding:24px 28px"><span style="color:#2DD4BF;font-size:24px;font-weight:700;letter-spacing:1px">PRGS</span></td></tr>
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

async function sendViaResend(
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

function inviteText(name: string, link: string, role: InviteRole, tempPassword?: string) {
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

async function issueInvite(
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
async function provisionUser(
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

const cleanEmail = (v: unknown) => {
  if (typeof v !== "string") throw new Error("email es requerido");
  const e = v.trim().toLowerCase();
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(e) || e.length > 254) {
    throw new Error("Email inválido");
  }
  return e;
};
const cleanName = (v: unknown) => {
  if (typeof v !== "string" || !v.trim()) throw new Error("name es requerido");
  return v.trim().slice(0, 120);
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });

  try {
    const { action, ...params } = await req.json();

    const getCaller = async () => {
      const jwt = (req.headers.get("Authorization") ?? "").replace(
        "Bearer ",
        "",
      );
      const { data: { user }, error } = await admin.auth.getUser(jwt);
      if (error || !user) throw new Error("No autorizado");
      const { data: profile } = await admin
        .from("profiles")
        .select("role")
        .eq("id", user.id)
        .single();
      return { user, role: profile?.role as string | undefined };
    };

    const requireAdmin = async () => {
      const { role } = await getCaller();
      if (role !== "admin") throw new Error("No autorizado");
    };

    if (action === "create_trainer") {
      await requireAdmin();
      const { email, name } = params;
      if (!email || !name) throw new Error("email y name son requeridos");
      const tempPassword = crypto.randomUUID().replace(/-/g, "").slice(0, 12) +
        "A1!";
      const { data, error } = await admin.auth.admin.createUser({
        email,
        password: tempPassword,
        email_confirm: true,
        user_metadata: { full_name: name, role: "trainer" },
      });
      if (error) throw error;
      return json({ user_id: data.user.id, temp_password: tempPassword });
    }

    if (action === "delete_user") {
      await requireAdmin();
      const { user_id } = params;
      if (!user_id) throw new Error("user_id es requerido");
      const { data: target } = await admin
        .from("profiles")
        .select("role")
        .eq("id", user_id)
        .single();
      if (target?.role === "admin") {
        throw new Error("No se puede eliminar un admin");
      }
      const { error } = await admin.auth.admin.deleteUser(user_id);
      if (error) throw error;
      return json({ ok: true });
    }

    // Delete one of the caller's own students (or any, if the caller is admin).
    // Cascade FKs remove the profile + athlete rows once the auth user is gone.
    if (action === "delete_student") {
      const { athlete_id } = params;
      if (!athlete_id) throw new Error("athlete_id es requerido");
      const caller = await getCaller();

      const { data: athlete } = await admin
        .from("athletes")
        .select("id, user_id, trainer_id, is_self")
        .eq("id", athlete_id)
        .maybeSingle();
      if (!athlete) throw new Error("Alumno no encontrado");
      // The trainer's own self row shares the trainer's auth user: deleting it
      // here would delete the trainer's account.
      if (athlete.is_self) throw new Error("No se puede eliminar el entrenamiento propio");

      if (caller.role !== "admin") {
        const { data: trainer } = await admin
          .from("trainers")
          .select("id")
          .eq("user_id", caller.user.id)
          .maybeSingle();
        if (!trainer || trainer.id !== athlete.trainer_id) {
          throw new Error("No autorizado");
        }
      }

      if (athlete.user_id) {
        // Deleting the auth user cascades to profiles → athletes.
        const { error } = await admin.auth.admin.deleteUser(athlete.user_id);
        if (error) throw error;
      } else {
        // Half-created athlete with no auth account: drop the row directly.
        const { error } = await admin
          .from("athletes")
          .delete()
          .eq("id", athlete_id);
        if (error) throw error;
      }
      return json({ ok: true });
    }

    if (action === "complete_first_login") {
      const { token, new_password } = params;
      if (typeof token !== "string" || token.length < 8) {
        throw new Error("Token inválido");
      }
      if (typeof new_password !== "string" || new_password.length < 6) {
        throw new Error("La contraseña debe tener al menos 6 caracteres");
      }
      const { data: tokenData } = await admin
        .from("invitation_tokens")
        .select("user_id, expires_at")
        .eq("token", token)
        .eq("is_used", false)
        .maybeSingle();
      if (!tokenData) throw new Error("Token inválido o expirado");
      if (new Date() > new Date(tokenData.expires_at)) {
        throw new Error("Token expirado");
      }
      const { error } = await admin.auth.admin.updateUserById(
        tokenData.user_id,
        { password: new_password },
      );
      if (error) throw error;
      await admin
        .from("profiles")
        .update({ first_login_at: new Date().toISOString() })
        .eq("id", tokenData.user_id);
      await admin
        .from("invitation_tokens")
        .update({ is_used: true })
        .eq("token", token);
      return json({ ok: true });
    }

    // Gym account: auth user (role gym) + profile + gyms row + invite email.
    if (action === "create_gym") {
      await requireAdmin();
      const email = cleanEmail(params.email);
      const name = cleanName(params.name);
      const max = params.max_students;
      if (
        max !== undefined && max !== null &&
        (!Number.isInteger(max) || max < 0 || max > 100000)
      ) throw new Error("Cupo inválido");
      const phone = typeof params.phone === "string"
        ? params.phone.trim().slice(0, 40) || null
        : null;
      let gymId = "";
      const { userId, tempPassword } = await provisionUser(
        email,
        name,
        "gym",
        async (uid) => {
          const { data, error } = await admin.from("gyms").insert({
            user_id: uid,
            name,
            phone,
            max_students: max ?? null,
          }).select("id").single();
          if (error) throw error;
          gymId = data.id;
        },
      );
      const invite = await issueInvite(userId, email, name, { kind: "gym" }, tempPassword);
      return json({ user_id: userId, gym_id: gymId, temp_password: tempPassword, ...invite });
    }

    // Profe de sala: trainer linked to the CALLER's gym (never from params).
    if (action === "create_gym_trainer") {
      const caller = await getCaller();
      if (caller.role !== "gym") throw new Error("No autorizado");
      const { data: gym } = await admin.from("gyms").select("id, name")
        .eq("user_id", caller.user.id).maybeSingle();
      if (!gym) throw new Error("No autorizado");
      const email = cleanEmail(params.email);
      const name = cleanName(params.name);
      const specialty = typeof params.specialty === "string"
        ? params.specialty.trim().slice(0, 120) || null
        : null;
      let trainerId = "";
      const { userId, tempPassword } = await provisionUser(
        email,
        name,
        "trainer",
        async (uid) => {
          const { data, error } = await admin.from("trainers").insert({
            user_id: uid,
            name,
            specialty,
            gym_id: gym.id,
          }).select("id").single();
          if (error) throw error;
          trainerId = data.id;
        },
      );
      const invite = await issueInvite(userId, email, name, {
        kind: "gym_trainer",
        gym: gym.name,
      }, tempPassword);
      return json({ user_id: userId, trainer_id: trainerId, temp_password: tempPassword, ...invite });
    }

    // Fresh token + email for an account that hasn't activated yet. Admin for
    // anyone non-admin; a gym only for its own profes.
    if (action === "resend_invitation") {
      const caller = await getCaller();
      const { user_id } = params;
      if (typeof user_id !== "string") throw new Error("user_id es requerido");
      const { data: target } = await admin.from("profiles")
        .select("role, first_login_at").eq("id", user_id).maybeSingle();
      if (!target || target.role === "admin" || target.role === "student") {
        throw new Error("Usuario no encontrado");
      }
      const { data: trainer } = await admin.from("trainers")
        .select("name, gym_id, gyms(name, user_id)").eq("user_id", user_id).maybeSingle();
      const { data: gymRow } = await admin.from("gyms")
        .select("name").eq("user_id", user_id).maybeSingle();
      const tGym = trainer?.gyms as { name: string; user_id: string } | null | undefined;
      if (caller.role === "gym") {
        if (!tGym || tGym.user_id !== caller.user.id) throw new Error("No autorizado");
      } else if (caller.role !== "admin") {
        throw new Error("No autorizado");
      }
      const { data: u } = await admin.auth.admin.getUserById(user_id);
      const email = u?.user?.email;
      if (!email) throw new Error("Usuario no encontrado");
      const role: InviteRole = gymRow
        ? { kind: "gym" }
        : tGym
        ? { kind: "gym_trainer", gym: tGym.name }
        : { kind: "trainer" };
      const name = (trainer?.name ?? gymRow?.name ?? "PRGS") as string;
      return json(await issueInvite(user_id, email, name, role));
    }

    // Email the first-login link. The recipient is NEVER taken from the request:
    // it is the auth user's own email, and the token must be a live invitation
    // for that user, so this cannot be used as a mail relay.
    if (action === "send_invitation") {
      await requireAdmin();
      const { user_id, token, temp_password } = params;
      if (typeof user_id !== "string" || typeof token !== "string") {
        throw new Error("user_id y token son requeridos");
      }
      if (
        temp_password !== undefined &&
        (typeof temp_password !== "string" || temp_password.length > 64)
      ) {
        throw new Error("Contraseña temporal inválida");
      }
      const { data: tok } = await admin
        .from("invitation_tokens")
        .select("expires_at")
        .eq("user_id", user_id)
        .eq("token", token)
        .eq("is_used", false)
        .maybeSingle();
      if (!tok || new Date() > new Date(tok.expires_at)) {
        throw new Error("Token inválido o expirado");
      }
      const { data: u, error: uErr } = await admin.auth.admin.getUserById(
        user_id,
      );
      const email = u?.user?.email;
      if (uErr || !email) throw new Error("Usuario no encontrado");
      const { data: trainer } = await admin
        .from("trainers")
        .select("name, gyms(name)")
        .eq("user_id", user_id)
        .maybeSingle();
      const name = (trainer?.name as string | undefined) ?? "entrenador";
      const gymName = (trainer?.gyms as { name: string } | null | undefined)?.name;
      const role: InviteRole = gymName
        ? { kind: "gym_trainer", gym: gymName }
        : { kind: "trainer" };

      const link = `${FIRST_LOGIN_BASE_URL}?token=${encodeURIComponent(token)}`;
      const html = invitationHtml(name, link, temp_password as string | undefined, role);
      const text = inviteText(name, link, role, temp_password as string | undefined);
      return json(
        await sendViaResend(email, "Tu invitación a PRGS", html, text),
      );
    }

    throw new Error("Acción desconocida");
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 400);
  }
});
