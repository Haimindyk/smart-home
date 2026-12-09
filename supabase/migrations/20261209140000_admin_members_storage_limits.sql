-- Only the household's admin (private.app_admin_ids(), see 20261209130000_ops_alerts.sql) may add a household member.
-- health-account checks this before calling register_health_member; the apps also ask, to explain the refusal.

-- For health-account (service role): is this member the admin?
create or replace function public.member_is_app_admin(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_member = any(private.app_admin_ids());
$$;
revoke all on function public.member_is_app_admin(uuid) from public, anon, authenticated;
grant execute on function public.member_is_app_admin(uuid) to service_role;

-- Upload limits. Attachments had no limit at all; profile photos are cropped and compressed before upload.
update storage.buckets set file_size_limit = 26214400 where id = 'attachments' and file_size_limit is null;
update storage.buckets set file_size_limit = 5242880, allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
  where id = 'avatars';
