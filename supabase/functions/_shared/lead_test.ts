import { assertEquals } from "jsr:@std/assert@1";
import { cleanResponses, contactOf, publicFields, SLUG_RE } from "./lead.ts";

const fields = publicFields([
  { key: "full_name", label: "Nombre", type: "text", required: true },
  { key: "phone", label: "Celular", type: "text", required: true },
  { key: "goal", label: "Objetivo", type: "singleChoice", options: ["Volumen", "Definición"] },
  { key: "days", label: "Días", type: "multiChoice", options: ["Lun", "Mar"], allow_other: true },
  { key: "age", label: "Edad", type: "number" },
  { key: "", label: "sin key" },
  { foo: "bar" },
]);

Deno.test("publicFields drops invalid entries and normalizes", () => {
  assertEquals(fields.length, 5);
  assertEquals(fields[0].required, true);
  assertEquals(fields[2].allow_other, false);
});

Deno.test("cleanResponses keeps known keys, trims, drops unknown", () => {
  const r = cleanResponses(fields, {
    full_name: "  Ana ",
    phone: "11 2345",
    goal: "Volumen",
    days: ["Lun", "Sáb", "Lun"],
    age: 30,
    hacker: "x",
  });
  assertEquals(r, {
    ok: true,
    responses: { full_name: "Ana", phone: "11 2345", goal: "Volumen", days: ["Lun", "Sáb"], age: "30" },
  });
});

Deno.test("cleanResponses enforces required, options and numbers", () => {
  assertEquals(cleanResponses(fields, { phone: "1" }).ok, false);
  assertEquals(cleanResponses(fields, { full_name: "A", phone: "1", goal: "Otra" }).ok, false);
  assertEquals(cleanResponses(fields, { full_name: "A", phone: "1", age: "treinta" }).ok, false);
  assertEquals(cleanResponses(fields, { full_name: "A".repeat(301), phone: "1" }).ok, false);
});

Deno.test("contactOf maps default keys", () => {
  assertEquals(contactOf({ full_name: "Ana", email: "A@B.COM", instagram: "@ana" }), {
    name: "Ana",
    email: "a@b.com",
    phone: null,
    instagram: "@ana",
  });
});

Deno.test("SLUG_RE", () => {
  assertEquals(SLUG_RE.test("alan-gabriel"), true);
  assertEquals(SLUG_RE.test("-alan"), false);
  assertEquals(SLUG_RE.test("Alan"), false);
  assertEquals(SLUG_RE.test("ab"), false);
});
