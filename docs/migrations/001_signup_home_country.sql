-- Migration 001: Preserve home_country from signup metadata in handle_new_user()
-- Run in Supabase Dashboard -> SQL Editor -> New Query

create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, email, full_name, role, status, home_country)
  values (
    new.id,
    coalesce(new.email, ''),
    coalesce(
      nullif(new.raw_user_meta_data->>'full_name', ''),
      nullif(new.raw_user_meta_data->>'name', ''),
      split_part(coalesce(new.email, ''), '@', 1)
    ),
    'student',
    'pending',
    coalesce(new.raw_user_meta_data->>'home_country', '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$ language plpgsql security definer set search_path = public;
