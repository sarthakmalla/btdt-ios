-- Migration 002: Add real last_online_at timestamp to public.profiles
-- Run in Supabase Dashboard -> SQL Editor -> New Query

alter table public.profiles
  add column if not exists last_online_at timestamptz;
