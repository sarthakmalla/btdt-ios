# BTDT Admin Guide

BTDT supports **role-based admin access** (`role = 'admin'` in the `profiles` table). Admins can:
- **Approve or reject** incoming students/peers (`status: pending → approved/rejected`).
- **Add or promote mentors** (including marking `.edu` verified).
- **Approve peer group join requests** (`group_memberships`).
- **Monitor activity** across bookings, chats, and users.

## 1. Make Yourself an Admin
1. Sign up normally in the BTDT iOS app (or Web app) with your email.
2. Open **Supabase Dashboard → Table Editor → `profiles`**.
3. Find your row and change:
   - `role` → `admin`
   - `status` → `approved`
4. Restart the app. The **Admin** tab will automatically appear.

## 2. Where to Manage Things
- **In-App Admin Tab (`btdt-ios`):** Best for quick approvals on your phone (pending students, mentor requests, group joins, and adding a mentor).
- **Web Admin Dashboard (`btdt-web`):** Best for scrolling through all users, bookings, and group requests on a larger screen.
