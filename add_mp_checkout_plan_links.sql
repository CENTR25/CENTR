-- Landing checkout via Mercado Pago plan links (2026-12-09).
-- The plan buttons now open the MP preapproval_plan link directly: no form,
-- so a checkout row starts WITHOUT email/name. They are filled from the MP
-- payment (payer email) or, as a fallback, from the prgs.app return page.
alter table public.mp_checkouts alter column email drop not null;
alter table public.mp_checkouts alter column name drop not null;
