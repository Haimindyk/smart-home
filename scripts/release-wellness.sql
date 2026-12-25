-- Executed by psql --single-transaction from the exact merged Git commit.
-- Do not replay the recovered historical migrations against the live project.
select pg_advisory_xact_lock(hashtextextended('smart-home:wellness-release',0));
select exists(select 1 from supabase_migrations.schema_migrations where version='20261103200306') as already_applied \gset
\if :already_applied
\echo 'Wellness migration already applied; no schema change.'
\else
\ir ../supabase/migrations/20261103200306_wellness_ai.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261103200306','wellness_ai',array['Applied from reviewed Git merge; see repository migration 20261103200306_wellness_ai.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261103203820') as training_applied \gset
\if :training_applied
\echo 'Training-data migration already applied.'
\else
\ir ../supabase/migrations/20261103203820_wellness_training_data.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261103203820','wellness_training_data',array['Applied from reviewed Git merge; see repository migration 20261103203820_wellness_training_data.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261104071640') as chat_applied \gset
\if :chat_applied
\echo 'Chat migration already applied.'
\else
\ir ../supabase/migrations/20261104071640_wellness_coach_chat.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261104071640','wellness_coach_chat',array['Applied from reviewed Git merge; see repository migration 20261104071640_wellness_coach_chat.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261104200318') as photo_budget_applied \gset
\if :photo_budget_applied
\echo 'Photo budget migration already applied.'
\else
\ir ../supabase/migrations/20261104200318_wellness_photo_budget.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261104200318','wellness_photo_budget',array['Applied from reviewed Git merge; see repository migration 20261104200318_wellness_photo_budget.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261115230302') as product_photos_applied \gset
\if :product_photos_applied
\echo 'Product-photo guards already applied.'
\else
\ir ../supabase/migrations/20261115230302_private_product_photos.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261115230302','private_product_photos',array['Applied from reviewed Git merge; see repository migration']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261118120000') as apns_applied \gset
\if :apns_applied
\echo 'APNs device table already applied.'
\else
\ir ../supabase/migrations/20261118120000_apns_devices.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261118120000','apns_devices',array['Applied from reviewed Git merge; see repository migration 20261118120000_apns_devices.sql']);
\endif


select exists(select 1 from supabase_migrations.schema_migrations where version='20261130090000') as member_auth_applied \gset
\if :member_auth_applied
\echo 'Household member authorization already applied.'
\else
\ir ../supabase/migrations/20261130090000_household_member_auth.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261130090000','household_member_auth',array['Applied from reviewed Git merge; see repository migration 20261130090000_household_member_auth.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261130100000') as reminders_applied \gset
\if :reminders_applied
\echo 'Task reminders already applied.'
\else
\ir ../supabase/migrations/20261130100000_task_reminders.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261130100000','task_reminders',array['Applied from reviewed Git merge; see repository migration 20261130100000_task_reminders.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261130110000') as retention_applied \gset
\if :retention_applied
\echo 'Activity log retention already applied.'
\else
\ir ../supabase/migrations/20261130110000_activity_log_retention.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261130110000','activity_log_retention',array['Applied from reviewed Git merge; see repository migration 20261130110000_activity_log_retention.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261130120000') as ai_quality_applied \gset
\if :ai_quality_applied
\echo 'AI quality summary already applied.'
\else
\ir ../supabase/migrations/20261130120000_wellness_ai_quality.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261130120000','wellness_ai_quality',array['Applied from reviewed Git merge; see repository migration 20261130120000_wellness_ai_quality.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261130130000') as client_errors_applied \gset
\if :client_errors_applied
\echo 'Client error reports already applied.'
\else
\ir ../supabase/migrations/20261130130000_client_errors.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261130130000','client_errors',array['Applied from reviewed Git merge; see repository migration 20261130130000_client_errors.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261130140000') as maintenance_applied \gset
\if :maintenance_applied
\echo 'Database maintenance already applied.'
\else
\ir ../supabase/migrations/20261130140000_db_maintenance.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261130140000','db_maintenance',array['Applied from reviewed Git merge; see repository migration 20261130140000_db_maintenance.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261202090000') as personal_sections_applied \gset
\if :personal_sections_applied
\echo 'Personal sections already applied.'
\else
\ir ../supabase/migrations/20261202090000_personal_sections.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261202090000','personal_sections',array['Applied from reviewed Git merge; see repository migration 20261202090000_personal_sections.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261202100000') as daily_metrics_applied \gset
\if :daily_metrics_applied
\echo 'Health daily metrics already applied.'
\else
\ir ../supabase/migrations/20261202100000_health_daily_metrics.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261202100000','health_daily_metrics',array['Applied from reviewed Git merge; see repository migration 20261202100000_health_daily_metrics.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261202110000') as section_tools_applied \gset
\if :section_tools_applied
\echo 'Section tools already applied.'
\else
\ir ../supabase/migrations/20261202110000_section_tools.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261202110000','section_tools',array['Applied from reviewed Git merge; see repository migration 20261202110000_section_tools.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261202120000') as flexible_reminders_applied \gset
\if :flexible_reminders_applied
\echo 'Flexible reminders already applied.'
\else
\ir ../supabase/migrations/20261202120000_flexible_reminders.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261202120000','flexible_reminders',array['Applied from reviewed Git merge; see repository migration 20261202120000_flexible_reminders.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261202130000') as task_comments_applied \gset
\if :task_comments_applied
\echo 'Task comments already applied.'
\else
\ir ../supabase/migrations/20261202130000_task_comments.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261202130000','task_comments',array['Applied from reviewed Git merge; see repository migration 20261202130000_task_comments.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261202140000') as reminder_proposals_applied \gset
\if :reminder_proposals_applied
\echo 'Reminder proposals already applied.'
\else
\ir ../supabase/migrations/20261202140000_reminder_proposals.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261202140000','reminder_proposals',array['Applied from reviewed Git merge; see repository migration 20261202140000_reminder_proposals.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261204100000') as chat_recipients_applied \gset
\if :chat_recipients_applied
\echo 'Chat recipients already applied.'
\else
\ir ../supabase/migrations/20261204100000_chat_recipients.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261204100000','chat_recipients',array['Applied from reviewed Git merge; see repository migration 20261204100000_chat_recipients.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261204120000') as reports_blocks_applied \gset
\if :reports_blocks_applied
\echo 'Reports, blocks and account deletion already applied.'
\else
\ir ../supabase/migrations/20261204120000_reports_blocks_account_deletion.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261204120000','reports_blocks_account_deletion',array['Applied from reviewed Git merge; see repository migration 20261204120000_reports_blocks_account_deletion.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261209120000') as pin_lockout_applied \gset
\if :pin_lockout_applied
\echo 'PIN login lockout already applied.'
\else
\ir ../supabase/migrations/20261209120000_pin_login_lockout.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261209120000','pin_login_lockout',array['Applied from reviewed Git merge; see repository migration 20261209120000_pin_login_lockout.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261209130000') as ops_alerts_applied \gset
\if :ops_alerts_applied
\echo 'Ops alerts already applied.'
\else
\ir ../supabase/migrations/20261209130000_ops_alerts.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261209130000','ops_alerts',array['Applied from reviewed Git merge; see repository migration 20261209130000_ops_alerts.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261209140000') as admin_members_applied \gset
\if :admin_members_applied
\echo 'Admin-only members and storage limits already applied.'
\else
\ir ../supabase/migrations/20261209140000_admin_members_storage_limits.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261209140000','admin_members_storage_limits',array['Applied from reviewed Git merge; see repository migration 20261209140000_admin_members_storage_limits.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261210090000') as shared_boards_applied \gset
\if :shared_boards_applied
\echo 'Shared boards, medical and document categories already applied.'
\else
\ir ../supabase/migrations/20261210090000_shared_boards_medical_documents.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261210090000','shared_boards_medical_documents',array['Applied from reviewed Git merge; see repository migration 20261210090000_shared_boards_medical_documents.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261210120000') as app_test_builds_applied \gset
\if :app_test_builds_applied
\echo 'App test builds already applied.'
\else
\ir ../supabase/migrations/20261210120000_app_test_builds.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261210120000','app_test_builds',array['Applied from reviewed Git merge; see repository migration 20261210120000_app_test_builds.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261213120000') as single_sign_in_applied \gset
\if :single_sign_in_applied
\echo 'Single sign-in per code already applied.'
\else
\ir ../supabase/migrations/20261213120000_single_sign_in.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261213120000','single_sign_in',array['Applied from reviewed Git merge; see repository migration 20261213120000_single_sign_in.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261213130000') as security_round_2_applied \gset
\if :security_round_2_applied
\echo 'Security round 2 already applied.'
\else
\ir ../supabase/migrations/20261213130000_security_round_2.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261213130000','security_round_2',array['Applied from reviewed Git merge; see repository migration 20261213130000_security_round_2.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261214120000') as watch_sign_in_applied \gset
\if :watch_sign_in_applied
\echo 'Watch sign-in slot already applied.'
\else
\ir ../supabase/migrations/20261214120000_watch_sign_in.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261214120000','watch_sign_in',array['Applied from reviewed Git merge; see repository migration 20261214120000_watch_sign_in.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261214130000') as meal_analysis_always_applied \gset
\if :meal_analysis_always_applied
\echo 'Meal analysis limits already applied.'
\else
\ir ../supabase/migrations/20261214130000_meal_analysis_always.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261214130000','meal_analysis_always',array['Applied from reviewed Git merge; see repository migration 20261214130000_meal_analysis_always.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261215120000') as gemini_only_applied \gset
\if :gemini_only_applied
\echo 'Gemini-only AI claim already applied.'
\else
\ir ../supabase/migrations/20261215120000_gemini_only.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261215120000','gemini_only',array['Applied from reviewed Git merge; see repository migration 20261215120000_gemini_only.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261216120000') as body_measurements_applied \gset
\if :body_measurements_applied
\echo 'Body measurements already applied.'
\else
\ir ../supabase/migrations/20261216120000_body_measurements.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261216120000','body_measurements',array['Applied from reviewed Git merge; see repository migration 20261216120000_body_measurements.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261216150000') as event_time_location_participants_applied \gset
\if :event_time_location_participants_applied
\echo 'Event time, location and participants already applied.'
\else
\ir ../supabase/migrations/20261216150000_event_time_location_participants.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261216150000','event_time_location_participants',array['Applied from reviewed Git merge; see repository migration 20261216150000_event_time_location_participants.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261218090000') as event_reminders_applied \gset
\if :event_reminders_applied
\echo 'Event reminders already applied.'
\else
\ir ../supabase/migrations/20261218090000_event_reminders.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261218090000','event_reminders',array['Applied from reviewed Git merge; see repository migration 20261218090000_event_reminders.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261219120000') as task_reminders_all_day_applied \gset
\if :task_reminders_all_day_applied
\echo 'All-day task reminders already applied.'
\else
\ir ../supabase/migrations/20261219120000_task_reminders_all_day.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261219120000','task_reminders_all_day',array['Applied from reviewed Git merge; see repository migration 20261219120000_task_reminders_all_day.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261220090000') as renewals_applied \gset
\if :renewals_applied
\echo 'Renewals already applied.'
\else
\ir ../supabase/migrations/20261220090000_renewals.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261220090000','renewals',array['Applied from reviewed Git merge; see repository migration 20261220090000_renewals.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261221090000') as aisles_gifts_guests_applied \gset
\if :aisles_gifts_guests_applied
\echo 'Shared aisles, gift ideas and guest links already applied.'
\else
\ir ../supabase/migrations/20261221090000_shared_aisles_gifts_guest_links.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261221090000','shared_aisles_gifts_guest_links',array['Applied from reviewed Git merge; see repository migration 20261221090000_shared_aisles_gifts_guest_links.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261222090000') as admin_sets_reminders_applied \gset
\if :admin_sets_reminders_applied
\echo 'Admin-set reminders already applied.'
\else
\ir ../supabase/migrations/20261222090000_admin_sets_reminders.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261222090000','admin_sets_reminders',array['Applied from reviewed Git merge; see repository migration 20261222090000_admin_sets_reminders.sql']);
\endif

select exists(select 1 from supabase_migrations.schema_migrations where version='20261226090000') as recurring_tasks_applied \gset
\if :recurring_tasks_applied
\echo 'Recurring tasks already applied.'
\else
\ir ../supabase/migrations/20261226090000_recurring_tasks.sql
insert into supabase_migrations.schema_migrations(version,name,statements)
values('20261226090000','recurring_tasks',array['Applied from reviewed Git merge; see repository migration 20261226090000_recurring_tasks.sql']);
\endif
