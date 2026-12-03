// Daily retention for chat media: deletes photo/video files in the private
// chat-media bucket 30 days after they were sent, so the bucket doesn't grow
// forever. Voice notes are kept. The message row stays and is stamped with
// attachment_purged_at; the app shows "archivo vencido" for it.
//
// Gated by the shared cron secret (header x-cron-secret == CRON_SECRET env,
// same secret as mp-reconcile); fails closed if unset. Not callable by users.
// Scheduled by schedule_purge_chat_media.sql (pg_cron + pg_net, secret read
// from Vault, never inlined).
import { createClient } from "npm:@supabase/supabase-js@2";

const RETENTION_DAYS = 30;
const BATCH = 100; // storage.remove() paths per call
const MAX_BATCHES = 20; // bound one run; the next day picks up the rest

function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const x = enc.encode(a);
  const y = enc.encode(b);
  let diff = x.length ^ y.length;
  const n = Math.max(x.length, y.length);
  for (let i = 0; i < n; i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Metodo no permitido" }, 405);

  const secret = Deno.env.get("CRON_SECRET");
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!secret || !url || !key) {
    console.error("purge-chat-media: missing configuration");
    return json({ error: "No configurado" }, 500);
  }
  if (!constantTimeEqual(req.headers.get("x-cron-secret") ?? "", secret)) {
    return json({ error: "No autorizado" }, 401);
  }

  const admin = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const cutoff = new Date(Date.now() - RETENTION_DAYS * 86_400_000).toISOString();

  let purged = 0;
  for (let b = 0; b < MAX_BATCHES; b++) {
    const { data: rows, error } = await admin.from("messages")
      .select("id, attachment_path")
      .in("attachment_type", ["image", "video"])
      .is("attachment_purged_at", null)
      .not("attachment_path", "is", null)
      .lt("created_at", cutoff)
      .order("created_at", { ascending: true })
      .limit(BATCH);
    if (error) {
      console.error("purge-chat-media: select failed", error.code);
      return json({ error: "Error temporal", purged }, 503);
    }
    if (!rows || rows.length === 0) break;

    // remove() ignores paths that are already gone, so a retry is safe.
    const { error: rmErr } = await admin.storage.from("chat-media")
      .remove(rows.map((r) => r.attachment_path as string));
    if (rmErr) {
      console.error("purge-chat-media: remove failed", rmErr.message);
      return json({ error: "Error temporal", purged }, 503);
    }

    const { error: upErr } = await admin.from("messages")
      .update({ attachment_purged_at: new Date().toISOString() })
      .in("id", rows.map((r) => r.id));
    if (upErr) {
      console.error("purge-chat-media: stamp failed", upErr.code);
      return json({ error: "Error temporal", purged }, 503);
    }
    purged += rows.length;
    if (rows.length < BATCH) break;
  }

  return json({ ok: true, purged });
});
