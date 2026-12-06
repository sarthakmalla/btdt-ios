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

## 3. Enable Storage Buckets (Avatars & Chat Attachments)
1. Go to **Storage** in the left sidebar.
2. Create two buckets:
   - `avatars` (set to **Public** so profile photos load in-app)
   - `chat-attachments` (keep **Private**, accessed via signed URLs)

## 4. Enable Realtime for Safe-Chat
1. Go to **Database → Replication** (or **Table Editor → chat_messages**).
2. Enable **Realtime** for `chat_messages` and `bookings` so messages and booking updates appear live.

## 5. Get Your API Keys
1. Go to **Project Settings → API**.
2. Copy:
   - **Project URL** (`SUPABASE_URL`, e.g., `https://xxxx.supabase.co`)
   - **anon / public key** (`SUPABASE_ANON_KEY`)
3. Add these to:
   - **iOS (`btdt-ios`):** `BTDT/SupabaseConfig.swift` (never commit real keys to a public repo; use `.xcconfig` or gitignored config for production).
   - **Web (`btdt-web`):** `.env` as `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY`.
