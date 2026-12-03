-- Run purge-chat-media daily at 08:00 UTC (05:00 Argentina). Reuses the
-- mp_cron_secret Vault secret (its value is the functions' CRON_SECRET env).
select cron.unschedule('purge-chat-media-daily')
where exists (select 1 from cron.job where jobname = 'purge-chat-media-daily');

select cron.schedule('purge-chat-media-daily', '0 8 * * *', $$
  select net.http_post(
    url := 'https://wtvjpxvcarclkxstmefr.supabase.co/functions/v1/purge-chat-media',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'mp_cron_secret')),
    body := '{}'::jsonb,
    timeout_milliseconds := 55000);
$$);
