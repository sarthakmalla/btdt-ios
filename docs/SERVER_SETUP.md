# BTDT Server Setup Guide (Supabase Free Tier)

This guide walks you through setting up the free Supabase backend for **BTDT iOS** and **BTDT Web**.

## 1. Create a Free Supabase Project
1. Go to [supabase.com](https://supabase.com) and sign in with GitHub.
2. Click **New Project** (Free Tier: $0/month, no credit card required).
3. Choose a project name (e.g., `btdt-prod`), set a strong database password, and pick the region closest to your users.
4. Wait ~1–2 minutes for the database to provision.

## 2. Run the Database Schema
1. In your Supabase Dashboard, open **SQL Editor** in the left sidebar.
2. Click **New Query**.
3. Copy and paste the entire contents of [`docs/supabase_schema.sql`](./supabase_schema.sql).
4. Click **Run** (or `Cmd + Enter`). You should see `Success. No rows returned`.

## 3. Enable Storage Buckets (Avatars, Mentor IDs & Chat Attachments)
1. Go to **Storage** in the left sidebar (also created automatically by `docs/supabase_schema.sql` along with RLS policies).
2. Confirm three buckets exist:
   - `avatars` (**Public** so profile photos load in-app)
   - `mentor-ids` (**Private**, admin & owner read only via signed URLs)
   - `chat-attachments` (**Private**, accessed via signed URLs)

## 4. Enable Realtime for Safe-Chat
1. Go to **Database → Replication** (or **Table Editor → chat_messages**).
2. Enable **Realtime** for `chat_messages` and `bookings` so messages and booking updates appear live.

## 5. Get Your API Keys
1. Go to **Project Settings → API**.
2. Copy:
   - **Project URL** (`SUPABASE_URL`, e.g., `https://xxxx.supabase.co`)
   - **anon / public key** (`SUPABASE_ANON_KEY`)
3. Configure keys in:
   - **iOS (`btdt-ios`):** `BTDT/SupabaseService.swift` (`SupabaseConfig`, reading optional `SUPABASE_URL` / `SUPABASE_ANON_KEY` env vars or built-in defaults; never commit private service-role keys).
   - **Web (`btdt-web`):** `.env` as `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY`.

## 6. Authentication Providers
- Enable **Email** and **Google** (add redirect URL `btdt://auth-callback`) in **Authentication → Providers / URL Configuration**.
- Enable **Apple** under **Authentication → Providers → Apple** if using Sign In with Apple on physical devices.
