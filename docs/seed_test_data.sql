-- ============================================================================
-- NEVER RUN ON PRODUCTION — LOCAL / DISPOSABLE STAGING SEED DATA ONLY
-- ============================================================================
-- BTDT (Been There, Done That) — Local Seed Mentors, Mentees, Chats, Bookings & Kit Tasks
-- IMPORTANT: Run docs/supabase_schema.sql first.
--
-- Safety guard: This script aborts automatically on any prod-named database AND
-- requires an explicit per-transaction opt-in before running on local/staging:
--   BEGIN;
--   SET LOCAL app.allow_local_seed = 'I_UNDERSTAND_LOCAL_ONLY';
--   -- (run this script)
--   COMMIT;
--
-- Passwords: A fresh random password is generated per run via gen_random_uuid(),
-- hashed with bcrypt, and printed once via RAISE NOTICE (never committed to git).
--
-- Seeded Mentors (approved, visible immediately in Mentors tab):
--   1. ananya.sharma@uwr.edu.pl   (India -> Poland / University of Wrocław)
--   2. aarav.patel@tum.de         (India -> Germany / TU Munich)
--   3. meera.iyer@rwth-aachen.de  (India -> Germany / RWTH Aachen)
--   4. david.okonkwo@ox.ac.uk     (Nigeria -> United Kingdom / University of Oxford)
--
-- Seeded Pending Mentor (visible in Admin Console queue):
--   5. kabir.verma@eth.ch         (India -> Switzerland / ETH Zürich)
--
-- Seeded Student Mentees (for testing Mentor <-> Mentee workflows):
--   6. priya.mentee@gmail.com     (India -> Poland / University of Wrocław)
--   7. rohan.mentee@gmail.com     (India -> Germany / TU Munich)

-- Hard safety guard: MUST execute before any DDL or DML.
do $$
declare
  v_db text := current_database();
begin
  if v_db ~* '(prod|production|live)' then
    raise exception 'SEED ABORTED: refusing to run seed script against prod-named database "%"', v_db;
  end if;

  if coalesce(current_setting('app.allow_local_seed', true), '') <> 'I_UNDERSTAND_LOCAL_ONLY' then
    raise exception 'SEED ABORTED: missing local opt-in (current_database="%"). Run "SET LOCAL app.allow_local_seed = ''I_UNDERSTAND_LOCAL_ONLY'';" inside a local/staging transaction first.', v_db;
  end if;
end $$;

-- Ensure additive profile columns exist before seeding
alter table public.profiles add column if not exists student_stage text default 'Applying';
alter table public.profiles add column if not exists accept_async boolean not null default true;
alter table public.profiles add column if not exists accept_calls boolean not null default true;
alter table public.profiles add column if not exists accept_pickup boolean not null default true;
alter table public.profiles add column if not exists available_days text[] default array['Mon','Tue','Wed','Thu','Fri'];
alter table public.profiles add column if not exists available_start text default '10:30';
alter table public.profiles add column if not exists available_end text default '18:00';
alter table public.profiles add column if not exists calendar_connected boolean not null default true;

do $$
declare
  v_ananya uuid := '11111111-1111-4111-8111-111111111101';
  v_aarav  uuid := '11111111-1111-4111-8111-111111111102';
  v_meera  uuid := '11111111-1111-4111-8111-111111111103';
  v_david  uuid := '11111111-1111-4111-8111-111111111104';
  v_kabir  uuid := '11111111-1111-4111-8111-111111111105';
  v_priya  uuid := '22222222-2222-4222-8222-222222222201';
  v_rohan  uuid := '22222222-2222-4222-8222-222222222202';

  v_grp_tum  uuid := '33333333-3333-4333-8333-333333333301';
  v_grp_rwth uuid := '33333333-3333-4333-8333-333333333302';
  v_grp_uwr  uuid := '33333333-3333-4333-8333-333333333303';
  v_grp_oxf  uuid := '33333333-3333-4333-8333-333333333304';

  v_thr_priya_ananya uuid := '44444444-4444-4444-8444-444444444401';
  v_thr_rohan_aarav  uuid := '44444444-4444-4444-8444-444444444402';
  v_thr_demo_ananya  uuid := '44444444-4444-4444-8444-444444444403';

  v_demo_user uuid;
  v_seed_pw text;
  v_pw_hash text;

  v_users jsonb;
  v_u jsonb;
  v_uid uuid;
  v_email text;
  v_name text;
begin
  set local search_path = public, auth, extensions;
  v_seed_pw := 'Btdt-' || replace(gen_random_uuid()::text, '-', '') || '!';
  v_pw_hash := crypt(v_seed_pw, gen_salt('bf'));

  v_users := jsonb_build_array(
    jsonb_build_object('id', v_ananya::text, 'email', 'ananya.sharma@uwr.edu.pl', 'name', 'Ananya Sharma'),
    jsonb_build_object('id', v_aarav::text,  'email', 'aarav.patel@tum.de',       'name', 'Aarav Patel'),
    jsonb_build_object('id', v_meera::text,  'email', 'meera.iyer@rwth-aachen.de','name', 'Meera Iyer'),
    jsonb_build_object('id', v_david::text,  'email', 'david.okonkwo@ox.ac.uk',   'name', 'David Okonkwo'),
    jsonb_build_object('id', v_kabir::text,  'email', 'kabir.verma@eth.ch',       'name', 'Kabir Verma'),
    jsonb_build_object('id', v_priya::text,  'email', 'priya.mentee@gmail.com',   'name', 'Priya Nair'),
    jsonb_build_object('id', v_rohan::text,  'email', 'rohan.mentee@gmail.com',   'name', 'Rohan Mehta')
  );

  -- 1. Seed auth.users & auth.identities cleanly (GoTrue requires empty strings rather than NULL in token columns)
  for v_u in select * from jsonb_array_elements(v_users)
  loop
    v_uid := (v_u->>'id')::uuid;
    v_email := v_u->>'email';
    v_name := v_u->>'name';

    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token,
      phone_change, phone_change_token, email_change_token_current, reauthentication_token
    ) values (
      '00000000-0000-0000-0000-000000000000',
      v_uid,
      'authenticated',
      'authenticated',
      v_email,
      v_pw_hash,
      now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('full_name', v_name),
      now(),
      now(),
      '', '', '', '', '', '', '', ''
    )
    on conflict (id) do nothing;

    insert into auth.identities (
      id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
    ) values (
      v_uid,
      v_uid,
      v_uid::text,
      jsonb_build_object('sub', v_uid::text, 'email', v_email, 'email_verified', true),
      'email',
      now(),
      now(),
      now()
    )
    on conflict (provider_id, provider) do nothing;
  end loop;

  -- 2. Seed rich mentor & mentee profiles
  insert into public.profiles (
    id, email, full_name, role, status, home_country, target_country, target_university,
    degree, year, bio, languages, aura, is_online, reply_minutes, edu_verified, edu_email,
    student_stage, accept_async, accept_calls, accept_pickup, available_days, available_start, available_end, calendar_connected
  ) values
    (
      v_ananya, 'ananya.sharma@uwr.edu.pl', 'Ananya Sharma', 'mentor', 'approved',
      'India', 'Poland', 'University of Wrocław',
      'MA International Relations', '2nd Year',
      'Moved from Bengaluru to Wrocław in 2024. Happy to walk you through D-visa apostilles, PESEL, dorm rooms near Grunwaldzki, and PKP airport trains.',
      array['English', 'Hindi', 'Polish'], 96, true, 12, true, 'ananya.sharma@uwr.edu.pl',
      'Applying', true, true, true, array['Mon','Tue','Wed','Thu','Sat'], '10:00', '18:00', true
    ),
    (
      v_aarav, 'aarav.patel@tum.de', 'Aarav Patel', 'mentor', 'approved',
      'India', 'Germany', 'TU Munich',
      'M.Sc. Informatics', '2nd Year',
      'Completed Uni-Assist VPD + blocked account from Pune. Can review your TUM SOP and guide you on Garching housing & MVV semester tickets.',
      array['English', 'Hindi', 'German'], 98, true, 9, true, 'aarav.patel@tum.de',
      'Applying', true, true, true, array['Mon','Wed','Thu','Fri'], '11:00', '19:00', true
    ),
    (
      v_meera, 'meera.iyer@rwth-aachen.de', 'Meera Iyer', 'mentor', 'approved',
      'India', 'Germany', 'RWTH Aachen',
      'M.Sc. Automotive Engineering', 'Alumni',
      'Helped 14 incoming RWTH students settle into Aachen. Ask me about Sperrkonto, TK insurance, Studierendenwerk dorm waitlists, and HiWi jobs.',
      array['English', 'Tamil', 'German'], 92, false, 22, true, 'meera.iyer@rwth-aachen.de',
      'Applying', true, true, false, array['Tue','Thu','Sun'], '14:00', '20:00', true
    ),
    (
      v_david, 'david.okonkwo@ox.ac.uk', 'David Okonkwo', 'mentor', 'approved',
      'Nigeria', 'United Kingdom', 'University of Oxford',
      'M.Sc. Financial Economics', '1st Year',
      'Navigating UK Student Route visa, IHS surcharge, college accommodation ballots, and settling into Oxford.',
      array['English', 'Yoruba'], 95, true, 15, true, 'david.okonkwo@ox.ac.uk',
      'Applying', true, true, false, array['Mon','Tue','Fri'], '12:00', '17:30', true
    ),
    (
      v_kabir, 'kabir.verma@eth.ch', 'Kabir Verma', 'mentor', 'pending',
      'India', 'Switzerland', 'ETH Zürich',
      'M.Sc. Robotics', '1st Year',
      'Submitted student ID for Zurich arrivals & WOKO shared flat applications.',
      array['English', 'Hindi', 'German'], 40, false, 30, false, 'kabir.verma@eth.ch',
      'Applying', true, true, true, array['Mon','Tue','Wed','Thu','Fri'], '10:30', '18:00', true
    ),
    (
      v_priya, 'priya.mentee@gmail.com', 'Priya Nair', 'student', 'approved',
      'India', 'Poland', 'University of Wrocław',
      'MA Communication Management', 'Fall 2026',
      'Incoming UWr student preparing apostilled transcripts and searching for private studio vs dorm options.',
      array['English', 'Hindi'], 25, true, 20, false, '',
      'Offer Letter Received', true, false, false, array['Mon','Tue','Wed','Thu','Fri'], '10:30', '18:00', true
    ),
    (
      v_rohan, 'rohan.mentee@gmail.com', 'Rohan Mehta', 'student', 'approved',
      'India', 'Germany', 'TU Munich',
      'M.Sc. Data Engineering', 'Fall 2026',
      'Admitted to TUM Garching! Working through Expatrio blocked account and MVV transit pass.',
      array['English', 'Hindi'], 30, true, 20, false, '',
      'Offer Letter Received', true, false, false, array['Mon','Tue','Wed','Thu','Fri'], '10:30', '18:00', true
    )
  on conflict (id) do update set
    full_name = excluded.full_name,
    role = excluded.role,
    status = excluded.status,
    home_country = excluded.home_country,
    target_country = excluded.target_country,
    target_university = excluded.target_university,
    degree = excluded.degree,
    year = excluded.year,
    bio = excluded.bio,
    languages = excluded.languages,
    aura = excluded.aura,
    is_online = excluded.is_online,
    reply_minutes = excluded.reply_minutes,
    edu_verified = excluded.edu_verified,
    edu_email = excluded.edu_email,
    student_stage = excluded.student_stage,
    accept_async = excluded.accept_async,
    accept_calls = excluded.accept_calls,
    accept_pickup = excluded.accept_pickup,
    available_days = excluded.available_days,
    available_start = excluded.available_start,
    available_end = excluded.available_end,
    calendar_connected = excluded.calendar_connected;

  -- 3. Seed Campus Peer Groups & Memberships (reuse existing groups if already present)
  if not exists (select 1 from public.peer_groups where university = 'TU Munich' and home_country = 'India') then
    insert into public.peer_groups (id, name, university, home_country) values (v_grp_tum, 'India → TU Munich Fall Intake', 'TU Munich', 'India');
  end if;
  if not exists (select 1 from public.peer_groups where university = 'RWTH Aachen' and home_country = 'India') then
    insert into public.peer_groups (id, name, university, home_country) values (v_grp_rwth, 'India → RWTH Aachen', 'RWTH Aachen', 'India');
  end if;
  if not exists (select 1 from public.peer_groups where university = 'University of Wrocław' and home_country = 'India') then
    insert into public.peer_groups (id, name, university, home_country) values (v_grp_uwr, 'India → University of Wrocław', 'University of Wrocław', 'India');
  end if;
  if not exists (select 1 from public.peer_groups where university = 'University of Oxford' and home_country = 'Nigeria') then
    insert into public.peer_groups (id, name, university, home_country) values (v_grp_oxf, 'Nigeria → University of Oxford', 'University of Oxford', 'Nigeria');
  end if;

  select id into v_grp_tum from public.peer_groups where university = 'TU Munich' and home_country = 'India' limit 1;
  select id into v_grp_uwr from public.peer_groups where university = 'University of Wrocław' and home_country = 'India' limit 1;

  insert into public.group_memberships (group_id, user_id, status) values
    (v_grp_uwr, v_priya, 'approved'),
    (v_grp_tum, v_rohan, 'approved'),
    (v_grp_uwr, v_ananya, 'approved'),
    (v_grp_tum, v_aarav, 'approved')
  on conflict (group_id, user_id) do update set status = excluded.status;

  -- 4. Seed Mentor <-> Mentee Chat Threads & Messages
  insert into public.chat_threads (id, student_id, mentor_id) values
    (v_thr_priya_ananya, v_priya, v_ananya),
    (v_thr_rohan_aarav,  v_rohan, v_aarav)
  on conflict (student_id, mentor_id) do nothing;

  -- Fetch canonical thread IDs in case threads existed under random IDs
  select id into v_thr_priya_ananya from public.chat_threads where student_id = v_priya and mentor_id = v_ananya limit 1;
  select id into v_thr_rohan_aarav  from public.chat_threads where student_id = v_rohan and mentor_id = v_aarav  limit 1;

  insert into public.chat_messages (id, thread_id, sender_id, text, created_at) values
    ('55555555-5555-4555-8555-555555555501', v_thr_priya_ananya, v_priya,  'Hi Ananya! Congrats on 2nd year at UWr. Should I apply for Olowek dorm or private studio?', now() - interval '2 hours'),
    ('55555555-5555-4555-8555-555555555502', v_thr_priya_ananya, v_ananya, 'Hey Priya! Apply for Olowek first through USOS — great location and super cheap. I added the dorm & apostille checklist to your Kit.', now() - interval '1 hour 40 minutes'),
    ('55555555-5555-4555-8555-555555555503', v_thr_rohan_aarav,  v_rohan,  'Hi Aarav! Got my TUM Garching admit. Which German SIM has solid 5G in Garching?', now() - interval '3 hours'),
    ('55555555-5555-4555-8555-555555555504', v_thr_rohan_aarav,  v_aarav,  'Welcome to Munich! Grab Fraenk eSIM or Telekom Prepaid on day one. Let us cover housing on our call tomorrow.', now() - interval '2 hours 20 minutes')
  on conflict (id) do nothing;

  -- 5. Seed Mentor <-> Mentee Bookings (pending, confirmed, completed)
  insert into public.bookings (id, student_id, mentor_id, tier, price_eur, status, notes) values
    ('66666666-6666-4666-8666-666666666601', v_priya, v_ananya, '1-on-1 Video Call', 25, 'pending',   'Thu · 10:00-18:00'),
    ('66666666-6666-4666-8666-666666666602', v_rohan, v_aarav,  '1-on-1 Video Call', 25, 'confirmed', 'Wed · 11:00-19:00'),
    ('66666666-6666-4666-8666-666666666603', v_rohan, v_meera,  'Async Q&A',         15, 'completed', 'Next Available')
  on conflict (id) do nothing;

  -- 6. Seed Personalized Mentor Kit Tasks pushed to Mentees
  insert into public.kit_tasks (id, user_id, mentor_id, phase, title, subtitle, mentor_note, is_done, decision) values
    ('77777777-7777-4777-8777-777777777701', v_priya, v_ananya, '1. Pre-Arrival & Applying', 'MEA Apostille on Bachelor Degree & Marksheets', 'Customized by Ananya Sharma', 'Book VFS slot early and carry 2 notarized Polish translations.', false, 'pending'),
    ('77777777-7777-4777-8777-777777777702', v_priya, v_ananya, '3. Post-Landing Setup',     'Orange Flex eSIM + MPK Urbancard Student Pass', 'Customized by Ananya Sharma', 'Activate Orange Flex at WRO airport; use student ISIC for 50% tram discount.', true,  'accepted'),
    ('77777777-7777-4777-8777-777777777703', v_rohan, v_aarav,  '3. Post-Landing Setup',     'Fraenk 12GB eSIM + MVV Deutschlandticket',      'Customized by Aarav Patel',   'Install Fraenk eSIM before boarding; order €29 Bavarian student D-Ticket via MVV app.', false, 'pending')
  on conflict (id) do nothing;

  -- 7. Optionally link a local demo student profile (replace placeholder email if desired) with Ananya at University of Wrocław
  select id into v_demo_user from public.profiles where email = 'demo.student@example.test' limit 1;
  if v_demo_user is not null then
    update public.profiles
      set target_university = 'University of Wrocław',
          target_country = 'Poland',
          home_country = 'India'
      where id = v_demo_user;

    insert into public.chat_threads (id, student_id, mentor_id)
      values (v_thr_demo_ananya, v_demo_user, v_ananya)
      on conflict (student_id, mentor_id) do nothing;

    select id into v_thr_demo_ananya
      from public.chat_threads
      where student_id = v_demo_user and mentor_id = v_ananya
      limit 1;

    insert into public.chat_messages (id, thread_id, sender_id, text, created_at) values
      ('55555555-5555-4555-8555-555555555509', v_thr_demo_ananya, v_ananya, 'Hey! Welcome to the UWr Wrocław mentor channel. Ask me anything about housing, PESEL, or campus setup.', now() - interval '30 minutes')
    on conflict (id) do nothing;

    insert into public.bookings (id, student_id, mentor_id, tier, price_eur, status, notes) values
      ('66666666-6666-4666-8666-666666666609', v_demo_user, v_ananya, 'Async Q&A', 15, 'confirmed', 'Mon · 10:00-18:00')
    on conflict (id) do nothing;

    insert into public.kit_tasks (id, user_id, mentor_id, phase, title, subtitle, mentor_note, is_done, decision) values
      ('77777777-7777-4777-8777-777777777709', v_demo_user, v_ananya, '4. Post-Arrival Essentials', 'UWr Dorm Check-In & PESEL Appointment', 'Customized by Ananya Sharma', 'Bring passport, tenancy contract, and UWr enrollment letter to Centrum Obslugi Mieszkanca.', false, 'pending')
    on conflict (id) do nothing;
  end if;

  raise notice 'SEED COMPLETE (local only). Ephemeral password generated for newly seeded test accounts (not stored in repo): %', v_seed_pw;
end $$;
