-- Chat: videos as attachments + 30-day retention for photos/videos.
--
-- 1. 'video' joins 'image'/'audio'. Same private chat-media bucket, same
--    participant-only storage policies and path CHECK (add_chat_attachments.sql).
-- 2. attachment_purged_at: stamped by the purge-chat-media Edge Function when
--    it deletes the file 30 days after sending; the row (and any text) stays.
-- 3. Bucket: 50 MB per file (was 10 MB) for short videos, + video MIME types.
--    Scheduling lives in schedule_purge_chat_media.sql (needs the function
--    deployed first).

alter table public.messages
  drop constraint if exists messages_attachment_type_check,
  add constraint messages_attachment_type_check
    check (attachment_type is null
           or attachment_type in ('image', 'audio', 'video'));

alter table public.messages
  add column if not exists attachment_purged_at timestamptz;

-- The purge job scans by age among un-purged photo/video messages.
create index if not exists messages_media_purge_idx
  on public.messages (created_at)
  where attachment_type in ('image', 'video') and attachment_purged_at is null;

update storage.buckets
set file_size_limit = 52428800,
    allowed_mime_types = array[
      'image/jpeg', 'image/png', 'image/webp', 'image/gif', 'image/heic',
      'audio/mp4', 'audio/x-m4a', 'audio/aac', 'audio/webm', 'audio/ogg',
      'audio/mpeg',
      'video/mp4', 'video/quicktime', 'video/webm']
where id = 'chat-media';
