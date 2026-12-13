-- Migration 008: Restrict chat_messages attachment URLs (image_url, pdf_url) to HTTPS Supabase Storage URLs
-- Run in Supabase Dashboard -> SQL Editor -> New Query
-- Update pfyswwiwbzbzkiuignxw.supabase.co below if deploying against a different Supabase project host.

alter table public.chat_messages
  drop constraint if exists chat_messages_image_url_supabase_https_chk;

alter table public.chat_messages
  add constraint chat_messages_image_url_supabase_https_chk
  check (
    image_url is null
    or (
      image_url ~* '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/(authenticated|public)/chat-attachments/[A-Za-z0-9._/%-]+$'
      and image_url not like '%..%'
    )
  ) not valid;

alter table public.chat_messages
  validate constraint chat_messages_image_url_supabase_https_chk;

alter table public.chat_messages
  drop constraint if exists chat_messages_pdf_url_supabase_https_chk;

alter table public.chat_messages
  add constraint chat_messages_pdf_url_supabase_https_chk
  check (
    pdf_url is null
    or (
      pdf_url ~* '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/(authenticated|public)/chat-attachments/[A-Za-z0-9._/%-]+$'
      and pdf_url not like '%..%'
    )
  ) not valid;

alter table public.chat_messages
  validate constraint chat_messages_pdf_url_supabase_https_chk;
