// Pure helpers for the public lead form (lead-form Edge Function). No I/O so
// they are unit-testable (lead_test.ts).

export type LeadFieldType = "text" | "longText" | "number" | "singleChoice" | "multiChoice";

export interface LeadField {
  key: string;
  label: string;
  type: LeadFieldType;
  required: boolean;
  options: string[];
  allow_other: boolean;
  helper?: string | null;
  placeholder?: string | null;
}

const TYPES: LeadFieldType[] = ["text", "longText", "number", "singleChoice", "multiChoice"];
export const SLUG_RE = /^[a-z0-9](?:[a-z0-9-]{1,38})[a-z0-9]$/;

const str = (v: unknown) => (typeof v === "string" ? v : "");

/** Stored jsonb -> the public field shape (drops editor-only/unknown props). */
export function publicFields(raw: unknown): LeadField[] {
  if (!Array.isArray(raw)) return [];
  const out: LeadField[] = [];
  for (const f of raw) {
    if (!f || typeof f !== "object") continue;
    const o = f as Record<string, unknown>;
    const key = str(o.key).trim();
    const label = str(o.label).trim();
    const type = TYPES.includes(o.type as LeadFieldType) ? (o.type as LeadFieldType) : "text";
    if (!key || !label) continue;
    out.push({
      key,
      label,
      type,
      required: o.required === true,
      options: Array.isArray(o.options) ? o.options.map(str).map((s) => s.trim()).filter(Boolean) : [],
      allow_other: o.allow_other === true,
      helper: str(o.helper).trim() || null,
      placeholder: str(o.placeholder).trim() || null,
    });
  }
  return out;
}

const MAX_LEN: Record<LeadFieldType, number> = {
  text: 300,
  number: 30,
  longText: 2000,
  singleChoice: 200,
  multiChoice: 200,
};

export type CleanResult =
  | { ok: true; responses: Record<string, string | string[]> }
  | { ok: false; error: string };

/**
 * Validate a submission against the form. Unknown keys are dropped; values are
 * trimmed and length-capped; choices must be listed options unless the field
 * allows "Otro". Returns a user-facing Spanish error on failure.
 */
export function cleanResponses(fields: LeadField[], raw: unknown): CleanResult {
  const input = raw && typeof raw === "object" && !Array.isArray(raw)
    ? raw as Record<string, unknown>
    : {};
  const out: Record<string, string | string[]> = {};
  for (const f of fields) {
    const v = input[f.key];
    const max = MAX_LEN[f.type];
    if (f.type === "multiChoice") {
      const arr = Array.isArray(v) ? v.map(str).map((s) => s.trim()).filter(Boolean) : [];
      const uniq = [...new Set(arr)].slice(0, 20);
      for (const s of uniq) {
        if (s.length > max) return { ok: false, error: `"${f.label}" es demasiado largo` };
        if (!f.options.includes(s) && !f.allow_other) {
          return { ok: false, error: `Opción inválida en "${f.label}"` };
        }
      }
      if (uniq.length) out[f.key] = uniq;
      else if (f.required) return { ok: false, error: `Completá "${f.label}"` };
      continue;
    }
    const s = (typeof v === "number" ? String(v) : str(v)).trim();
    if (!s) {
      if (f.required) return { ok: false, error: `Completá "${f.label}"` };
      continue;
    }
    if (s.length > max) return { ok: false, error: `"${f.label}" es demasiado largo` };
    if (f.type === "number" && !/^\d+([.,]\d+)?$/.test(s)) {
      return { ok: false, error: `"${f.label}" tiene que ser un número` };
    }
    if (f.type === "singleChoice" && !f.options.includes(s) && !f.allow_other) {
      return { ok: false, error: `Opción inválida en "${f.label}"` };
    }
    out[f.key] = s;
  }
  if (Object.keys(out).length === 0) return { ok: false, error: "Completá el formulario" };
  return { ok: true, responses: out };
}

const pick = (r: Record<string, string | string[]>, keys: string[]) => {
  for (const k of keys) {
    const v = r[k];
    if (typeof v === "string" && v.trim()) return v.trim();
  }
  return null;
};

/** Contact columns for the inbox, from the default field keys. */
export function contactOf(r: Record<string, string | string[]>) {
  return {
    name: pick(r, ["full_name", "name", "nombre"]),
    email: pick(r, ["email", "e_mail", "mail"])?.toLowerCase() ?? null,
    phone: pick(r, ["phone", "celular", "whatsapp", "telefono"]),
    instagram: pick(r, ["instagram", "ig"]),
  };
}
