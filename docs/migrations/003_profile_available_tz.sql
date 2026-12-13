-- Migration 003: Add mentor IANA timezone identifier for availability hours
-- Run in Supabase Dashboard -> SQL Editor -> New Query

alter table public.profiles
  add column if not exists available_tz text;
