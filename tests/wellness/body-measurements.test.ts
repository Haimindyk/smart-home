import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {it,expect} from 'vitest';
import {payloadSchemas} from '@/lib/health/model';
it('validates body measurements in the database and on the web',async()=>{
 const db=new PGlite();
 try{
  const sql=readFileSync(new URL('../../supabase/migrations/20261216120000_body_measurements.sql',import.meta.url),'utf8');
  await db.exec(sql.slice(0,sql.indexOf('create table public.body_measurements')));
  const valid=async(d:unknown)=>(await db.query<{v:boolean}>('select public.body_measurement_valid($1::jsonb) v',[JSON.stringify(d)])).rows[0].v;
  const cases:[unknown,boolean][]=[
   [{date:'2026-12-16',waist:84.5},true],
   [{date:'2026-12-16',chest:102,hips:98,neck:38,arm:35,thigh:58,bodyFat:18},true],
   [{date:'2026-12-16'},false],
   [{date:'2026-12-16',waist:5},false],
   [{date:'2026-12-16',bodyFat:80},false],
   [{date:'2026-12-16',shoe:42},false],
   [{date:'2026-12-16',waist:'84'},false],
   [{waist:84},false],
  ];
  for(const [d,ok] of cases){
   expect(await valid(d)).toBe(ok);
   expect(payloadSchemas.body_measurements.safeParse(d).success).toBe(ok);
  }
 }finally{await db.close()}
},30000);

it('removes body measurements when nutrition or all health data is deleted',async()=>{
 const db=new PGlite();
 try{
  const sql=readFileSync(new URL('../../supabase/migrations/20261216120000_body_measurements.sql',import.meta.url),'utf8');
  await db.exec(`
   create function public.wellness_chat_clear(p uuid) returns void language sql as $$select$$;
   create function public.health_delete_module_pre_chat(p uuid,m text) returns void language sql as $$select$$;
   create table public.body_measurements(owner_user_id uuid);
   create table public.wellness_chat_threads(owner_user_id uuid);
   create table public.health_daily_metrics(owner_user_id uuid);`);
  await db.exec(sql.slice(sql.indexOf('create or replace function public.health_delete_module')));
  const me='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', other='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const count=async()=>(await db.query<{n:number}>(`select count(*)::int n from public.body_measurements where owner_user_id='${me}'`)).rows[0].n;
  await db.exec(`insert into public.body_measurements values ('${me}'),('${other}')`);
  await db.query(`select public.health_delete_module($1,'workouts')`,[me]);
  expect(await count()).toBe(1);
  await db.query(`select public.health_delete_module($1,'nutrition')`,[me]);
  expect(await count()).toBe(0);
  expect((await db.query<{n:number}>('select count(*)::int n from public.body_measurements')).rows[0].n).toBe(1);
 }finally{await db.close()}
},30000);
